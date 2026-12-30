package CPU_TEST.peripheral.Dma

import CPU_TEST.Soc.{Resources, SystemMap}
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi.Axi4

class DmaCore(bus: DmaBus, mem: Axi4, requests: Bits, captureLost: Bits, withAdc: Boolean) extends Area {
  import bus._
  val expanded = requests.getWidth == 64
  val engine = new DmaEngine(mem, expanded, withAdc)
  val spiSources = if (expanded) Seq(3,Resources.spi2.request) else Seq(3)
  val owner = Reg(UInt(3 bits)) init 0
  val irq, enabled, busy, eligible, grant = Bits(8 bits)
  val flags = Bits(32 bits)
  val clear = Mux(writing(1), selected, B(0,32 bits))
  val sw = Mux(writing(5), selected(7 downto 0), B(0,8 bits))
  val probe = RegInit(False)
  val sourceInUse, ccrInUse = Bits(8 bits)
  val rxAbort, txAbort, spiRxEnabled, spiAbort = Bits(spiSources.size bits)
  val timerMap = Seq((SystemMap.gtimBase,8),(SystemMap.atimBase,14)) ++
    (if (expanded) Resources.timers.map(t => (t.address,t.request+1)) else Nil)
  val channels = Array.tabulate(8) { i => new Area {
    val base = 16 + 8*i
    val control = Reg(Bits(16 bits)) init 0
    val length, remaining = Reg(UInt(16 bits)) init 0
    val pa, ma = Reg(UInt(32 bits)) init 0
    val mux = Reg(Bits(13 bits)) init 0
    val source = mux(5 downto 0).asUInt
    val group = mux(12 downto 8).asUInt
    val priority = control(13 downto 12).asUInt
    val pending = Reg(UInt(3 bits)) init 0
    val extra = Reg(UInt(5 bits)) init 0
    val status, error = Reg(Bits(4 bits)) init 0
    val validate = RegInit(False)
    val active = control(0)
    val owned = !engine.free && owner === i
    val configurable = !active && !owned
    val writeControl = writing(base)
    val newCtrl = merged(control)
    val stop = writeControl && !newCtrl(0)
    val start = writeControl && configurable && newCtrl(0)
    val serialLevel = (source >= 1 && source <= 6) || (if (expanded) source >= 32 && source <= 39 else False)
    val level = if (withAdc) serialLevel || source === 52 else serialLevel
    val pulse = (source >= 7 && source <= 21) || (if (expanded) source >= 40 && source <= 51 else False)
    val request = requests.resize(64)(source)
    val arrival = active && ((pulse && request) || (source === 31 && sw(i)))
    val ready = source === 0 || (level && request) || pending =/= 0 || extra =/= 0
    enabled(i) := active
    busy(i) := owned
    // Report an overwritten capture only for the channel actually reading that CCR.
    val pages = timerMap.map { case (addr,_) => pa(31 downto 12) === (addr >> 12) }
    // A direct CCR read clears the shared capture flag, regardless of its trigger.
    val ccrAddr = pages.reduce(_ || _) && pa(1 downto 0) === 0 &&
      pa(11 downto 0) >= 0x34 && pa(11 downto 0) <= 0x40
    val ccrSlot = OHToUInt(Vec(pages).asBits) ## pa(3 downto 2)
    val lost = active && !control(4) && timerMap.indices.map { t =>
      pages(t) && (0 until 4).map { c =>
        captureLost(t*4+c) && source === timerMap(t)._2+c && pa(11 downto 0) === 0x34+4*c
      }.reduce(_ || _)
    }.reduce(_ || _)
    val spiRx = spiSources.map(id => source === id)
    val spiTx = spiSources.map(id => source === id+1)
    val paired = spiSources.indices.map(k => spiTx(k) && spiRxEnabled(k)).reduce(_ || _)
    val noPeer = start && newCtrl(14) && !paired
    val peerAbort = noPeer || ((active || start) && spiSources.indices.map { k =>
      (spiRx(k) && txAbort(k)) || (spiTx(k) && rxAbort(k))
    }.reduce(_ || _))
    val abort = peerAbort || lost
    eligible(i) := active && !stop && !abort && (ready || validate)
    val take = grant(i) && ready && extra === 0 && !level && source =/= 0
    val overflow = arrival && pending === 7 && !take
    // Drain an accepted AXI operation after an abort, without declaring a successful batch.
    val success = owned && engine.done && !abort && error === 0
    val complete = success && remaining === 1
    val half = success && length > 1 && remaining-1 === (length >> 1).resize(16)
    val conflict = start && ((level && sourceInUse(i)) || (ccrAddr && !newCtrl(4) && ccrInUse(i)))
    val fault = owned && engine.failed
    val events = overflow ## (fault || conflict || abort) ## half ## complete
    status := (status & ~clear(i*4,4 bits)) | events
    flags(i*4,4 bits) := status
    irq(i) := (status & (control(15) ## control(3 downto 1))).orR

    when(configurable) {
      when(writeControl) { control := newCtrl }
      when(writing(base+1)) { length := merged(length.asBits).asUInt; remaining := merged(length.asBits).asUInt }
      when(writing(base+2)) { pa := merged(pa.asBits).asUInt }
      when(writing(base+3)) { ma := merged(ma.asBits).asUInt }
      when(writing(base+4)) { mux := merged(mux) & B(if (expanded) 0x1f3f else 0x1f1f,13 bits) }
    }
    when(start) {
      validate := True; remaining := length; error := 0
    }
    when(grant(i)) {
      validate := False
      when(ready) {
        when(extra =/= 0) { extra := extra-1 } otherwise { extra := group }
      }
    }
    when(arrival && !take && !overflow) { pending := pending+1 }
    when(take && !arrival) { pending := pending-1 }
    when(success) { remaining := remaining-1 }
    when(complete && control(5) && active && !stop) { remaining := length; extra := 0 }
    when(peerAbort) { error := 6 }
    when(lost) { error := 7 }
    when(fault && error === 0) { error := engine.cause.asBits }
    when(conflict) { error := 1 }
    // EN=0 blocks new grants. An already selected item drains with its old context.
    when(stop || abort || conflict || fault || (complete && !control(5))) {
      control(0) := False; pending := 0; extra := 0; validate := False
    }
    words(base) := control.resized
    words(base+1) := remaining.asBits.resized
    words(base+2) := pa.asBits
    words(base+3) := ma.asBits
    words(base+4) := mux.resized
    words(base+5) := (extra ## pending ## owned ## active).resized
    words(base+6) := error.resized
    words(base+7) := length.asBits.resized
  }}

  // Maintain a separate rotation cursor at each priority, even across idle cycles.
  val cursors = Vec.fill(4)(Reg(Bits(8 bits)) init 1)
  val levels = Vec((0 until 4).map(p => eligible & Vec(channels.map(_.priority === p).toSeq).asBits))
  val best = Mux(levels(3).orR,U(3,2 bits),Mux(levels(2).orR,U(2,2 bits),Mux(levels(1).orR,U(1,2 bits),U(0,2 bits))))
  val winner = OHMasking.roundRobin(levels(best),cursors(best))
  grant := Mux(engine.free,winner,B(0,8 bits))
  engine.launch := grant.orR
  // Reject a second owner when EN is written, even when the original channel is busy.
  for (i <- channels.indices) {
    sourceInUse(i) := channels.indices.filter(_ != i).map { j =>
      (enabled(j) || busy(j)) && channels(j).source === channels(i).source
    }.reduce(_ || _)
    ccrInUse(i) := channels.indices.filter(_ != i).map { j =>
      val other = channels(j)
      (enabled(j) || busy(j)) && other.ccrAddr && !other.control(4) && other.ccrSlot === channels(i).ccrSlot
    }.reduce(_ || _)
  }
  when(engine.launch) {
    owner := OHToUInt(grant)
    cursors(best) := grant.rotateLeft(1)
    probe := !(grant & Vec(channels.map(_.ready).toSeq).asBits).orR
  }
  // Before ARVALID, discard a grant whose captured value was overwritten.
  // Once ARVALID is visible the AXI transaction must drain normally.
  engine.captureAbort := channels.map(ch => ch.owned && (ch.lost || ch.error === 7)).reduce(_ || _)
  engine.probeOnly := probe
  engine.ctrl := Vec(channels.map(_.control).toSeq)(owner)
  engine.pBase := Vec(channels.map(_.pa).toSeq)(owner)
  engine.mBase := Vec(channels.map(_.ma).toSeq)(owner)
  engine.source := Vec(channels.map(_.source).toSeq)(owner)
  engine.group := Vec(channels.map(_.group).toSeq)(owner)
  val length = Vec(channels.map(_.length).toSeq)(owner)
  val left = Vec(channels.map(_.remaining).toSeq)(owner)
  engine.offset := length-left
  engine.badConfig := length === 0 || (engine.source === 0 && engine.ctrl(5))
  // Simultaneously enabled SPI channels form a pair. An explicit stop also breaks the pair.
  // Only local faults propagate, never the peer's resulting TE (no combinational feedback).
  for (k <- spiSources.indices) {
    spiRxEnabled(k) := channels.map(ch => ch.active && ch.spiRx(k)).reduce(_ || _)
    rxAbort(k) := channels.map(ch => ch.spiRx(k) && (ch.fault || (ch.active && ch.stop))).reduce(_ || _)
    txAbort(k) := channels.map(ch => ch.spiTx(k) && (ch.fault || (ch.active && ch.stop))).reduce(_ || _)
    spiAbort(k) := rxAbort(k) || txAbort(k) || channels.map(ch => ch.spiTx(k) && ch.owned && !ch.active).reduce(_ || _)
  }
  words(0) := flags; words(1) := 0; words(2) := requests(31 downto 0)
  words(3) := (busy ## enabled).resized
  words(4) := Vec(channels.map(_.status(2)).toSeq).asBits.resized
  words(5) := 0; words(6) := B((requests.getWidth << 8) | 8,32 bits); words(7) := B(0x444d0100,32 bits)
  for(i <- 8 until 16) words(i) := (if (i == 9) requests.resize(64)(63 downto 32) else B(0,32 bits))
}
