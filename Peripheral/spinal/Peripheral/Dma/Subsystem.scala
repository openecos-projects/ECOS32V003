package CPU_TEST.peripheral.Dma

import CPU_TEST.Soc.{MemoryFabric, SystemMap}
import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4.axilite.{AxiLite4, AxiLite4Utils}
import spinal.lib.bus.misc.SizeMapping

/** Synthesis cut at the CPU, Flash, PSRAM and seven external MMIO leaves.
  * Keep the real DMA master and register paths internal, including the shared Lite bridge.
  */
case class DmaSubsystem() extends Component {
  import AxiLite4Utils._
  noIoPrefix()
  val windows = Seq(0,1,2,3,4,5,6,8).map(i => SizeMapping(SystemMap.mmio.base + i * 4096,4096))
  val io = new Bundle {
    val cpu = slave(Axi4(SystemMap.initiator))
    val flash, psram = master(Axi4(SystemMap.target))
    val peripheral = Vec(master(AxiLite4(PeripheralConfig.Axi4LiteCfg)),windows.size-1)
    val requests = in Bits(19 bits)
    val captureLost = in Bits(8 bits)
    val irq = out Bits(8 bits)
    val spiAbort = out Bool()
  }
  val fabric = MemoryFabric()
  val dma = DmaController()
  io.cpu >> fabric.io.m(0)
  dma.io.mem >> fabric.io.m(1)
  fabric.port(SystemMap.flash) >> io.flash
  fabric.port(SystemMap.psram) >> io.psram
  dma.io.captureLost := io.captureLost
  dma.io.requests := B(0,12 bits) ## io.requests ## False
  dma.io.requests(4) := io.requests(3) && !(dma.io.spiRxEnabled && io.requests(2))
  io.irq := dma.io.irq
  io.spiAbort := dma.io.spiAbort
  val mmio = fabric.port(SystemMap.mmio)
  val rd = Axi4Unburster(Axi4IdRemover(mmio.toReadOnly()),1,1)
  val wr = Axi4Unburster(Axi4IdRemover(mmio.toWriteOnly()),1,1)
  val reads = Axi4ReadOnlyDecoder(rd.config,windows,1)
  val writes = Axi4WriteOnlyDecoder(wr.config,windows,1)
  rd >> reads.io.input
  wr >> writes.io.input
  val ports = io.peripheral.toSeq.patch(2,Seq(dma.io.axi),0)
  for ((port,i) <- ports.zipWithIndex) {
    port << reads.io.outputs(i).toLite()
    port << writes.io.outputs(i).toLite()
  }
}

object GenerateDmaSubsystem extends App {
  Sys.spinalConfig.generateVerilog(DmaSubsystem())
}
