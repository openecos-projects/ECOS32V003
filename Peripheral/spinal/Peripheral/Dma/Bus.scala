package CPU_TEST.peripheral.Dma

import CPU_TEST.Soc.SystemMap
import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi.Axi4
import spinal.lib.bus.amba4.axilite.AxiLite4

case class DmaController(base: BigInt = SystemMap.dmaBase, expanded: Boolean = false,
                         withAdc: Boolean = false) extends Component {
  require(!withAdc || expanded)
  require(base % 4096 == 0)
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val mem = master(Axi4(SystemMap.initiator))
    val requests = in Bits((if (expanded) 64 else 32) bits)
    val captureLost = in Bits((if (expanded) 16 else 8) bits)
    val spi2RxEnabled, spi2Abort = expanded generate out(Bool())
    val irq = out Bits(8 bits)
    val spiRxEnabled, spiAbort, clockBusy = out Bool()
  }
  val bus = new DmaBus(io.axi, base, expanded)
  val core = new DmaCore(bus, io.mem, io.requests, io.captureLost, withAdc)
  io.irq := core.irq
  io.spiRxEnabled := core.spiRxEnabled(0)
  io.spiAbort := core.spiAbort(0)
  if (expanded) {
    io.spi2RxEnabled := core.spiRxEnabled(1)
    io.spi2Abort := core.spiAbort(1)
  }
  io.clockBusy := core.enabled.orR || core.busy.orR
}

/** Capture AW and W independently, commit once, and snapshot reads before writes. */
class DmaBus(a: AxiLite4, base: BigInt, expanded: Boolean) extends Area {
  val words = Vec(Bits(32 bits), 80)
  def valid(addr: UInt): Bool = {
    val offset = addr(11 downto 0)
    addr(31 downto 12) === (base >> 12) && addr(1 downto 0) === 0 &&
      (offset < 32 || (offset >= 64 && offset < 320))
  }
  val aw = a.aw.stage()
  val w = a.w.stage()
  val bv = RegInit(False)
  val rv = RegInit(False)
  a.b.valid := bv
  a.r.valid := rv
  aw.ready := w.valid && (!bv || a.b.ready)
  w.ready := aw.valid && (!bv || a.b.ready)
  when(a.b.fire) { bv := False }
  when(aw.fire) { bv := True }
  val legal = valid(aw.addr)
  a.b.resp := RegNextWhen(!legal ## False, aw.fire) init 0
  val mask = Cat((0 until 4).map(i => B(8 bits, default -> w.strb(i))))
  val selected = w.data & mask
  def writing(index: Int): Bool = aw.fire && legal && aw.addr(8 downto 2) === index && w.strb.orR
  def merged(old: Bits): Bits = ((old.resize(32) & ~mask) | selected).resize(old.getWidth)

  a.ar.ready := !rv || a.r.ready
  when(a.r.fire) { rv := False }
  when(a.ar.fire) { rv := True }
  val readable = valid(a.ar.addr) || (if (expanded) a.ar.addr === base + 0x24 else False)
  a.r.data := RegNextWhen(Mux(readable, words(a.ar.addr(8 downto 2)), B(0,32 bits)), a.ar.fire) init 0
  a.r.resp := RegNextWhen(!readable ## False, a.ar.fire) init 0
}

object DmaGen extends App {
  Sys.spinalConfig.generateVerilog(DmaController())
}
