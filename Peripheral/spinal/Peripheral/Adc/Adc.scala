package CPU_TEST.peripheral.Adc

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

case class AxiLite4Adc() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val trigger = in Bool()
    val irq, dma, busy, start = out Bool()
    val channel = out UInt(4 bits)
    val tag = out UInt(8 bits)
    val responseTag = in UInt(8 bits)
    val valid = in Bool()
    val sample = in Bits(12 bits)
  }
  val base = 0x40030000L
  val a = io.axi
  val cr = Reg(Bits(6 bits)) init 0
  val ier = Reg(Bits(8 bits)) init 0
  val flags = Reg(Bits(6 bits)) init 0
  val timing = Reg(Bits(32 bits)) init 0x01000000
  val len = Reg(Bits(6 bits)) init 0
  val seq0 = Reg(Bits(32 bits)) init 0
  val seq1 = Reg(Bits(8 bits)) init 0
  val jseq = Reg(Bits(16 bits)) init 0
  val win = Reg(Bits(32 bits)) init 0x0fff0000
  val en = cr(0)
  val preparing, pending, injected = RegInit(False)
  val count = Reg(UInt(16 bits)) init 0
  val ch = Reg(UInt(4 bits)) init 0
  io.channel := ch
  io.start := preparing && count === 0 && en

  class Group(size: Int, sequence: Bits, val last: UInt) extends Area {
    val active, full = RegInit(False)
    val value = Reg(Bits(12 bits)) init 0
    val index = Reg(UInt(log2Up(size) bits)) init 0
    val next = sequence.resize(4 << index.getWidth).subdivideIn(4 bits)(index).asUInt
    val available = active && !full
    val result = Mux(full, value, B(0, 12 bits))
  }
  val regular = new Group(10, seq1 ## seq0, len(3 downto 0).asUInt)
  val inj = new Group(4, jseq, len(5 downto 4).asUInt)
  io.busy := regular.active || inj.active || preparing || pending
  val status = flags ## inj.full ## regular.full
  io.irq := (status & ier).orR
  io.dma := cr(4) && regular.full

  // Capture AW and W independently. Only a committed pair may issue a command.
  // Release READY synchronously one edge after reset deassertion.
  val live = RegNext(True) init False
  val aw, wd, bv, be = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data = Reg(Bits(32 bits))
  val lanes = Reg(Bits(4 bits))
  a.aw.ready := live && !aw && !bv
  a.w.ready := live && !wd && !bv
  when(a.aw.fire) { aw := True; addr := a.aw.addr }
  when(a.w.fire) { wd := True; data := a.w.data; lanes := a.w.strb }
  a.b.valid := bv
  a.b.resp := be ## False
  when(a.b.fire) { bv := False }
  val commit = aw && wd
  val mask = Bits(32 bits)
  for (i <- 0 until 4) mask(8*i, 8 bits) := B(8 bits, default -> lanes(i))
  val selected = data & mask
  def write(offset: Int): Bool = commit && addr === base + offset
  def update(reg: Bits, allowed: BigInt = 0xffffffffL): Unit = {
    reg := (((reg.resize(32) & ~mask) | selected) & B(allowed, 32 bits)).resized
  }
  val config = Seq((24, timing, 0xffff00ffL), (28, len, 63L), (32, seq0, 0xffffffffL),
    (36, seq1, 255L), (40, jseq, 65535L), (44, win, 0x0fff0fffL))
  when(commit) {
    aw := False; wd := False; bv := True
    be := !((Seq(0,4,8,12) ++ config.map(_._1)).map(write).reduce(_ || _))
  }
  when(write(0)) { update(cr) }
  when(write(8)) { flags := flags & ~selected(7 downto 2) }
  when(write(12)) { update(ier) }
  for ((offset, reg, bits) <- config) {
    when(write(offset) && lanes.orR) {
      when(en || io.busy) { flags(5) := True } otherwise { update(reg, bits) }
    }
  }

  // Remember whether the AR snapshot owned a result. A stalled empty read
  // cannot consume a conversion that arrives before RREADY.
  val rv, re, pop, jpop = RegInit(False)
  val rd = Reg(Bits(32 bits)) init 0
  a.ar.ready := live && !rv
  a.r.valid := rv
  a.r.data := rd
  a.r.resp := re ## False
  when(a.ar.fire) {
    rv := True; rd := 0; re := True
    pop := a.ar.addr === base + 16 && regular.full
    jpop := a.ar.addr === base + 20 && inj.full
    val reads = Seq(0 -> cr, 4 -> B(0,32 bits), 8 -> (io.busy ## status), 12 -> ier,
      16 -> regular.result, 20 -> inj.result) ++ config.map(x => x._1 -> x._2)
    for ((offset, value) <- reads) {
      when(a.ar.addr === base + offset) { rd := value.resized; re := False }
    }
  }
  when(a.r.fire) {
    rv := False
    when(pop) { regular.full := False }
    when(jpop) { inj.full := False }
  }

  val disable = write(0) && lanes(0) && !data(0)
  val ext = io.trigger && cr(2)
  val run = en && !disable
  for ((g, id) <- Seq(regular, inj).zipWithIndex) {
    val external = ext && (if (id == 0) !cr(3) else cr(3))
    val software = write(4) && selected(id)
    val draining = pending && !Mux(injected, inj.active, regular.active)
    when(run && (software || external)) {
      when(draining || g.active || (software && external)) { flags(3) := True }
      when(!draining && !g.active) {
        when(if (id == 0) g.last > 9 else False) { flags(5) := True } otherwise {
          g.active := True; g.index := 0
        }
      }
    }
  }
  // Grant at conversion boundaries. Neither group may overwrite unread data.
  val choice = Mux(inj.available, inj.next, regular.next)
  when(run && !pending && !preparing && (inj.available || regular.available)) {
    when(choice > 9 || (cr(5) && win(11 downto 0).asUInt > win(27 downto 16).asUInt)) {
      flags(5) := True
      when(inj.available) { inj.active := False } otherwise { regular.active := False }
    } otherwise {
      ch := choice; injected := inj.available; preparing := True
      count := timing(7 downto 0).asUInt.resized
    }
  }
  when(preparing) {
    count := count - 1
    when(io.start) {
      preparing := False; pending := True
      val limit = timing(31 downto 16).asUInt
      count := Mux(limit === 0, U(0,16 bits), limit - 1)
    }
  }
  when(!run) {
    preparing := False; regular.active := False; inj.active := False
  }
  // Advance the tag on timeout too, so a late result cannot fill the next DR.
  val tag = Reg(UInt(8 bits)) init 0
  io.tag := tag
  when(pending) {
    when(io.valid && io.responseTag === tag) {
      tag := tag + 1
      pending := False
      when(run && Mux(injected, inj.active, regular.active)) {
        when(cr(5) && (io.sample.asUInt < win(11 downto 0).asUInt ||
                       io.sample.asUInt > win(27 downto 16).asUInt)) { flags(2) := True }
        for ((g, id) <- Seq(regular, inj).zipWithIndex) {
          when(if (id == 1) injected else !injected) {
            g.value := io.sample; g.full := True
            when(g.index === g.last) {
              flags(id) := True; g.index := 0
              g.active := (if (id == 0) cr(1) else False)
            } otherwise { g.index := g.index + 1 }
          }
        }
      }
    } elsewhen(count === 0) {
      tag := tag + 1
      pending := False; cr(0) := False; flags(4) := True
      regular.active := False; inj.active := False
    } otherwise { count := count - 1 }
  }
}

object AdcRegression extends App {
  for (mhz <- Seq(50, 80, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"Peripheral/Adc/test/target/$mhz").generateVerilog(AxiLite4Adc())
  }
}
