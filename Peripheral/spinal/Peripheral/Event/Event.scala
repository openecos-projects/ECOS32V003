package CPU_TEST.peripheral.Event

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

object EventMap {
  val base = 0x4000d000L
  val sinks = 5 // GTIM ITR1, ATIM ITR1, DMA20, DMA21, ADC trigger
}

/** One registered pulse per sink per cycle. No combinational timer feedback. */
case class AxiLite4Event(base: BigInt = EventMap.base, expanded: Boolean = false, withExti: Boolean = false) extends Component {
  require(!withExti || expanded)
  val sinks = if (expanded) 7 else EventMap.sinks
  val pins = if (expanded) 40 else 16
  val timersCount = if (expanded) 4 else 2
  val lastSource = 2*pins + timersCount + 1 + (if (withExti) 16 else 0)
  val selectorWidth = log2Up(lastSource+1)
  require(base >= 0 && base < (BigInt(1) << 32) && base % 4096 == 0)
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val rise, fall = in Bits(pins bits)
    val trgo, pulseMode = in Bits(timersCount bits)
    val exti = withExti generate (in Bits(16 bits))
    val events = out Bits(sinks bits)
  }
  val a = io.axi
  val route = Vec.fill(sinks)(Reg(UInt(selectorWidth bits)) init 0)
  val sticky = Reg(Bits(sinks bits)) init 0
  val last = RegNext(io.trgo) init 0
  val timers = io.trgo & (io.pulseMode | ~last)
  val aw, w, bv, be, rv, re = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, rd = Reg(Bits(32 bits))
  val mask = Reg(Bits(4 bits))
  val live = !ClockDomain.current.isResetActive
  a.aw.ready := live && !aw && !bv
  a.w.ready := live && !w && !bv
  a.ar.ready := live && !rv
  when(a.aw.fire) { aw := True; addr := a.aw.addr }
  when(a.w.fire) { w := True; data := a.w.data; mask := a.w.strb }
  a.b.valid := bv; a.b.resp := be ## False
  a.r.valid := rv; a.r.data := rd; a.r.resp := re ## False
  when(a.b.fire) { bv := False }
  when(a.r.fire) { rv := False }
  val commit = aw && w
  val select = addr >= base && addr < base + 4*sinks && addr(1 downto 0) === 0
  val status = addr === base + 0x20
  val trigger = addr === base + 0x24
  val legal = (select && data.asUInt <= lastSource) || ((status || trigger) && !data(31 downto sinks).orR)
  val write = commit && mask.andR && legal
  when(commit) {
    aw := False; w := False; bv := True
    be := !(mask.andR && legal || (!mask.orR && (select || status || trigger)))
  }
  val softwareFire = write && trigger
  val clear = data(sinks-1 downto 0).andMask(write && status)
  val hit = Bits(sinks bits)
  for (i <- 0 until sinks) {
    when(write && addr === base + 4*i) { route(i) := data(selectorWidth-1 downto 0).asUInt }
    // IDs 1..16 rising, 17..32 falling, 33/34 GTIM/ATIM, 35 software.
    val legacy = (softwareFire && data(i)) ## timers(1 downto 0) ## io.fall(15 downto 0) ## io.rise(15 downto 0) ## False
    val sources = if (expanded) timers(3 downto 2) ## io.fall(39 downto 16) ## io.rise(39 downto 16) ## legacy else legacy
    val all = if (withExti) io.exti ## sources else sources
    hit(i) := all.resize(1 << selectorWidth)(route(i))
  }
  io.events := RegNext(hit) init 0
  sticky := (sticky & ~clear) | hit
  when(a.ar.fire) {
    rv := True; rd := 0; re := True
    for (i <- 0 until sinks) {
      when(a.ar.addr === base + 4*i) { rd := route(i).asBits.resized; re := False }
    }
    when(a.ar.addr === base + 0x20) { rd := sticky.resized; re := False }
    when(a.ar.addr === base + 0x24) { re := False }
    when(a.ar.addr === base + 0x28) { rd := B(0x45560100L,32 bits); re := False }
  }
}

object EventGen extends App {
  Sys.spinalConfig.generateVerilog(AxiLite4Event())
}
