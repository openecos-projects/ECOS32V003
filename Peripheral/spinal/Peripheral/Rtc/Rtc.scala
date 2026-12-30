package CPU_TEST.peripheral.Rtc

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

object RtcMap { val base = 0x40014000L }

case class AxiLite4Rtc(externalLsi: Boolean = false) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val lsi = externalLsi generate (in Bool())
    val coldResetn, dbp, backupReset = in Bool()
    val irq, alarm, second, calClock = out Bool()
  }
  val sys = ClockDomain.current
  val reload = if (externalLsi) 39999 else 32767
  val backupResetn = io.coldResetn && !io.backupReset
  def backup(clk: Bool) = {
    val raw = ClockDomain(clk, reset = backupResetn,
      config = ClockDomainConfig(resetKind = ASYNC, resetActiveLevel = LOW))
    raw.copy(reset = raw(BufferCC(True, init = False)))
  }
  val bus = backup(sys.readClockWire)
  bus.setSynchronousWith(sys)
  val tx = new ClockingArea(bus) {
    // Only use the release synchronizer as a reset tree. A separate data
    // flop advertises availability after the first live bus edge.
    val ready = RegNext(True) init False
    val req = RegInit(False)
    val taken = externalLsi generate RegInit(False)
    val op = Reg(UInt(3 bits)) init 0
    val value = Reg(Bits(32 bits)) init 0
  }
  val rtc = new ClockingArea(if (externalLsi) backup(io.lsi) else bus) {
    val tick = if (externalLsi) True else {
      val hz = sys.frequency.getValue.toInt
      require(hz > 32768)
      val phase = Reg(UInt(log2Up(hz) bits)) init 0
      val carry = phase >= hz - 32768
      phase := phase + 32768
      when(carry) { phase := phase - (hz - 32768) }
      carry
    }
    val div64 = Reg(UInt(6 bits)) init 0
    val pulse = RegInit(False)
    val cr = Reg(Bits(4 bits)) init 0
    val flags = Reg(Bits(3 bits)) init 0
    val prl, div = Reg(UInt(20 bits)) init reload
    val cnt = Reg(UInt(32 bits)) init 0
    val alr = Reg(UInt(32 bits)) init U(0xffffffffL,32 bits)
    val cal = Reg(UInt(8 bits)) init 0
    val fraction = Reg(UInt(20 bits)) init 0
    val sum = fraction +^ cal.resize(20)
    val req = if (externalLsi) BufferCC(tx.req, init = False) else tx.req
    val done = RegInit(False)
    val cmd = req =/= done
    val op = cloneOf(tx.op)
    val value = cloneOf(tx.value)
    if (externalLsi) {
      op.addTag(crossClockDomain)
      value.addTag(crossClockDomain)
    }
    op := tx.op
    value := tx.value
    done := req
    when(cmd && op === 1) { flags := flags & ~value(2 downto 0) }
    when(tick) {
      div64 := div64 + 1
      pulse := False
      when(cr(0) && !(cmd && (op === 2 || op === 4))) {
        fraction := sum.resized
        when(!sum.msb) {
          div := div - 1
          when(div === 0) {
            val next = cnt + 1
            div := prl
            cnt := next
            pulse := True
            flags(0) := True
            when(next === alr) { flags(1) := True }
            when(cnt.andR) { flags(2) := True }
          }
        }
      }
    }
    when(cmd) {
      switch(op) {
        is(0) { cr := value.resized }
        is(2) { prl := value.asUInt.resized; div := value.asUInt.resized }
        is(4) { cnt := value.asUInt; div := prl }
        is(5) { alr := value.asUInt }
        is(6) { cal := value.asUInt.resized; fraction := 0 }
      }
    }
    val interrupts = flags & cr(3 downto 1)
    val irqLevel = RegNext(interrupts.orR) init False
    val alarmLevel = RegNext(interrupts(1)) init False
    // Hold every field, including the applied command token, until consumed.
    val frame = done ## cal ## alr ## cnt ## div ## prl ## flags ## cr
    val snapshots = externalLsi generate new Area {
      val published = RegInit(False)
      val publish = published === BufferCC(tx.taken, init = False)
      val image = RegNextWhen(frame, publish) init 0
      when(publish) { published := !published }
    }
  }
  io.second := rtc.pulse
  io.calClock := rtc.div64.msb
  val rx = new ClockingArea(bus) {
    val valid = Bool()
    val image = Bits(120 bits)
    if (externalLsi) {
      io.irq := BufferCC(rtc.irqLevel, init = False)
      io.alarm := BufferCC(rtc.alarmLevel, init = False)
      val token = BufferCC(rtc.snapshots.published, init = False)
      val received = RegInit(False)
      val held = Reg(Bits(120 bits)) init ((BigInt(reload) << 7) | (BigInt(reload) << 27) | (BigInt(0xffffffffL) << 79))
      held.addTag(crossClockDomain)
      when(token =/= tx.taken) {
        held := rtc.snapshots.image
        received := True
        tx.taken := token
      }
      valid := received
      image := held
    } else {
      // Single clock: AR capture already samples the complete state atomically.
      io.irq := rtc.irqLevel
      io.alarm := rtc.alarmLevel
      valid := tx.ready
      image := rtc.frame
    }
    val busy = tx.req =/= image.msb
  }
  val a = io.axi
  val aw, w, bv, be, rv, re = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, rd = Reg(Bits(32 bits))
  val mask = Reg(Bits(4 bits))
  val live = !sys.isResetActive
  a.aw.ready := live && !aw && !bv
  a.w.ready := live && !w && !bv
  a.ar.ready := live && !rv
  a.b.valid := live && bv
  a.b.resp := be ## False
  a.r.valid := live && rv
  a.r.resp := re ## False
  a.r.data := rd
  when(a.aw.fire) { aw := True; addr := a.aw.addr }
  when(a.w.fire) { w := True; data := a.w.data; mask := a.w.strb }
  when(a.b.fire) { bv := False }
  when(a.r.fire) { rv := False }
  def mapped(x: UInt) = x(31 downto 5) === (RtcMap.base >> 5) && x(1 downto 0) === 0
  val index = addr(4 downto 2)
  val legal = (index === 0 && data.asUInt < 16) || (index === 1 && data.asUInt < 8) ||
    (index === 2 && data.asUInt < (1 << 20)) || index === 4 || index === 5 ||
    (index === 6 && data.asUInt < 256)
  val accept = mapped(addr) && legal && mask.andR && io.dbp && !rx.busy && tx.ready
  when(aw && w) {
    aw := False; w := False; bv := True
    be := !(accept || (mapped(addr) && !mask.orR))
  }
  val post = new ClockingArea(bus) {
    when(live && aw && w && accept) {
      tx.req := !tx.req
      tx.op := index
      tx.value := data
    }
  }
  when(a.ar.fire) {
    rv := True; re := !mapped(a.ar.addr); rd := 0
    when(mapped(a.ar.addr)) {
      switch(a.ar.addr(4 downto 2)) {
        is(0) { rd := rx.image(3 downto 0).resized }
        is(1) { rd := rx.image(6 downto 4).resized }
        is(2) { rd := rx.image(26 downto 7).resized }
        is(3) { rd := rx.image(46 downto 27).resized }
        is(4) { rd := rx.image(78 downto 47) }
        is(5) { rd := rx.image(110 downto 79) }
        is(6) { rd := rx.image(118 downto 111).resized }
        is(7) { rd := B(0,29 bits) ## Bool(externalLsi) ## rx.valid ## rx.busy }
      }
    }
  }
}

object RtcGen extends App {
  for (mhz <- Seq(50,80,100); external <- Seq(false,true)) {
    val dir = if (external) s"${mhz}lsi" else mhz.toString
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory=s"Peripheral/Rtc/test/target/$dir").generateVerilog(AxiLite4Rtc(external))
  }
}
