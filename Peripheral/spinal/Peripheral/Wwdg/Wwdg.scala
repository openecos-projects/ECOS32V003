package CPU_TEST.peripheral.Wwdg

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

object WwdgMap {
  val base = 0x4000a000L
  val start = 0x57570001L
  val feed = 0x57570002L
}

/** Ungated slot clock. The SoC captures trip in the cold reset domain. */
case class AxiLite4Wwdg(base: BigInt = WwdgMap.base) extends Component {
  require(base >= 0 && base < (BigInt(1) << 32) && base % 4096 == 0)
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val irq, trip = out Bool()
  }
  val a = io.axi
  val active, warning, irqEn = RegInit(False)
  val reload, window = Reg(UInt(12 bits)) init 4095
  val warnAt, count = Reg(UInt(12 bits)) init 0
  val scale = Reg(UInt(2 bits)) init 2
  val phase = Reg(UInt(16 bits)) init 0
  val tick = scale.mux(0 -> phase(3 downto 0).andR, 1 -> phase(7 downto 0).andR,
                       2 -> phase(11 downto 0).andR, 3 -> phase.andR)
  val open = count <= window
  io.irq := irqEn && warning

  // One address and one data slot, either order. B/R stalls never stop the timer.
  val aw, w, bv, be, rv, re = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, rd = Reg(Bits(32 bits))
  val mask = Reg(Bits(4 bits))
  val live = !ClockDomain.current.isResetActive
  a.aw.ready := live && !aw && !bv
  a.w.ready := live && !w && !bv
  a.ar.ready := live && !rv
  a.b.valid := bv
  a.b.resp := be ## False
  a.r.valid := rv
  a.r.resp := re ## False
  a.r.data := rd
  when(a.aw.fire) { aw := True; addr := a.aw.addr }
  when(a.w.fire) { w := True; data := a.w.data; mask := a.w.strb }
  when(a.b.fire) { bv := False }
  when(a.r.fire) { rv := False }
  def mapped(x: UInt) = x(31 downto 4) === (base >> 4) && x(1 downto 0) === 0
  val commit = aw && w
  val write = commit && mapped(addr) && mask.andR
  val cmd = addr(3 downto 2)
  val start = write && cmd === 0 && !active && data === B(WwdgMap.start, 32 bits) && warnAt < reload
  val feed = write && cmd === 0 && active && data === B(WwdgMap.feed, 32 bits)
  val cfg = write && cmd === 1 && !active && data(31 downto 30) === 0 && data(15 downto 12) === 0 &&
    data(27 downto 16).orR && data(27 downto 16).asUInt <= data(11 downto 0).asUInt
  val pre = write && cmd === 2 && !active && data(31 downto 17) === 0 && data(15 downto 12) === 0
  val clear = write && cmd === 3 && data === 2
  when(commit) {
    aw := False; w := False; bv := True
    be := !(start || feed || cfg || pre || clear || (mapped(addr) && !mask.orR))
  }
  when(cfg) {
    reload := data(11 downto 0).asUInt
    window := data(27 downto 16).asUInt
    scale := data(29 downto 28).asUInt
  }
  when(pre) { warnAt := data(11 downto 0).asUInt; irqEn := data(16) }
  when(clear) { warning := False }
  val expire = active && tick && count === 1
  io.trip := expire || (feed && !open)
  when(start || (feed && open && !expire)) {
    active := True; count := reload; phase := 0; warning := False
  } elsewhen(active) {
    phase := phase + 1
    when(tick) {
      phase := 0
      when(count > 1) {
        count := count - 1
        when(count === (warnAt + 1)) { warning := True }
      }
    }
  }
  when(a.ar.fire) {
    rv := True; re := !mapped(a.ar.addr); rd := 0
    when(mapped(a.ar.addr)) {
      switch(a.ar.addr(3 downto 2)) {
        is(0) { rd := B(0x57440100L, 32 bits) }
        is(1) { rd := B(0,2 bits) ## scale ## window ## B(0,4 bits) ## reload }
        is(2) { rd := B(0,15 bits) ## irqEn ## B(0,4 bits) ## warnAt }
        is(3) { rd := B(0,4 bits) ## count ## B(0,13 bits) ## (active && open) ## warning ## active }
      }
    }
  }
}

object WwdgGen extends App {
  Sys.spinalConfig.generateVerilog(AxiLite4Wwdg())
}
