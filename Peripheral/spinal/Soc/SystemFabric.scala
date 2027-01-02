package CPU_TEST.Soc

import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.misc.SizeMapping

object SystemMap {
  val bank0 = SizeMapping(0x10000000L, 8 * 1024)
  val bank1 = SizeMapping(0x10002000L, 12 * 1024)
  val flash = SizeMapping(0x20000000L, 16 * 1024 * 1024)
  // 0x30000000..0x307fffff stays unmapped (DECERR) in this configuration.
  val mmio = SizeMapping(Resources.base, Resources.size)
  val dmaBase = 0x40002000L
  val gtimBase = 0x40004000L
  val atimBase = 0x40008000L
  val regions = Seq(bank0, flash, mmio, bank1)
  // Only CPU traffic is routed here. The bridge rejects holes in this aperture.
  val bootRom = SizeMapping(0x1fff0000L, 4096)
  val interrupts = SizeMapping(0xe0000000L, 0x02000000L)
  // AXI INCR bursts must stay within one 4 KiB page, hence within a target.
  require(regions.forall(r => r.base % 4096 == 0 && r.size % 4096 == 0))
  require(bank0.end + 1 == bank1.base)
  val target = PeripheralConfig.Axi4Cfg
  require(target.idWidth == 1)
  val initiator = target.copy(idWidth = 0)
}

/** Independent read/write round-robin per target. ID 0 = CPU, ID 1 = DMA. */
case class SystemFabric(withInterrupts: Boolean = false, bootImage: Option[Seq[BigInt]] = None) extends Component {
  import SystemMap._
  noIoPrefix()
  val io = new Bundle {
    val irqBus = withInterrupts generate master(Axi4(initiator))
    val m = Vec(slave(Axi4(initiator)), 2)
    val s = Vec(master(Axi4(target)), regions.size)
  }
  def port(region: SizeMapping): Axi4 = io.s(regions.indexOf(region))

  val rom = if (withInterrupts) Some(BootRom(bootImage)) else None
  val routes = io.m.zipWithIndex.map { case (host, index) =>
    val local = withInterrupts && index == 0
    val map = if (local) regions :+ interrupts :+ bootRom else regions
    val read = Axi4ReadOnlyDecoder(initiator, map, pendingMax = 1)
    val write = Axi4WriteOnlyDecoder(initiator, map, pendingMax = 1)
    if (local) {
      read.io.outputs(regions.size) >> io.irqBus
      write.io.outputs(regions.size) >> io.irqBus
      read.io.outputs.last >> rom.get.io.axi
      write.io.outputs.last >> rom.get.io.axi
    }
    host >> read.io.input
    // The decoder's synthetic DECERR data is don't-care and can follow a
    // different host's live target during a stall. Define it at our boundary.
    host.r.data.allowOverride
    when(read.io.input.r.resp === B"11") { host.r.data := 0 }
    host >> write.io.input
    (read.io.outputs, write.io.outputs)
  }
  for (i <- regions.indices) {
    val read = Axi4ReadOnlyArbiter(target, 2)
    val write = Axi4WriteOnlyArbiter(target, 2, routeBufferSize = 1)
    for (j <- routes.indices) {
      routes(j)._1(i) >> read.io.inputs(j)
      routes(j)._2(i) >> write.io.inputs(j)
    }
    read.io.output >> io.s(i)
    write.io.output >> io.s(i)
  }
}
