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
  val psram = SizeMapping(0x30000000L, 8 * 1024 * 1024)
  val mmio = SizeMapping(0x40000000L, 0x10000)
  val dmaBase = 0x40002000L
  val gtimBase = 0x40004000L
  val atimBase = 0x40008000L // 0x40007000 reserved for SysTick
  val regions = Seq(bank0, flash, psram, mmio, bank1)
  // AXI INCR bursts must stay within one 4 KiB page, hence within a target.
  require(regions.forall(r => r.base % 4096 == 0 && r.size % 4096 == 0))
  require(bank0.end + 1 == bank1.base)
  val target = PeripheralConfig.Axi4Cfg
  require(target.idWidth == 1)
  val initiator = target.copy(idWidth = 0)
}

/** Independent read/write round-robin per target. ID 0 = CPU, ID 1 = DMA. */
case class SystemFabric() extends Component {
  import SystemMap._
  noIoPrefix()
  val io = new Bundle {
    val m = Vec(slave(Axi4(initiator)), 2)
    val s = Vec(master(Axi4(target)), regions.size)
  }
  def port(region: SizeMapping): Axi4 = io.s(regions.indexOf(region))

  val routes = io.m.map { host =>
    val read = Axi4ReadOnlyDecoder(initiator, regions, pendingMax = 1)
    val write = Axi4WriteOnlyDecoder(initiator, regions, pendingMax = 1)
    host >> read.io.input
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
