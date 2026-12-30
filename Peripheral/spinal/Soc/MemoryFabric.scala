package CPU_TEST.Soc

import CPU_TEST.peripheral.Sram.AxiSram
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi.Axi4
import spinal.lib.bus.misc.SizeMapping

/** Shared synthesis boundary for the SoC and standalone memory-path timing checks. */
case class MemoryFabric(withInterrupts: Boolean = false, bootImage: Option[Seq[BigInt]] = None) extends Component {
  import SystemMap._
  noIoPrefix()
  private val external = Seq(flash, mmio)
  val io = new Bundle {
    val irqBus = withInterrupts generate master(Axi4(initiator))
    val m = Vec(slave(Axi4(initiator)), 2)
    val s = Vec(master(Axi4(target)), external.size)
  }
  def port(region: SizeMapping): Axi4 = io.s(external.indexOf(region))

  val xbar = SystemFabric(withInterrupts, bootImage)
  if (withInterrupts) xbar.io.irqBus >> io.irqBus
  for (i <- io.m.indices) io.m(i) >> xbar.io.m(i)
  for (region <- external) xbar.port(region) >> port(region)
  val sram0 = AxiSram(bank0)
  val sram1 = AxiSram(bank1)
  xbar.port(bank0) >> sram0.io.axi
  xbar.port(bank1) >> sram1.io.axi
}
