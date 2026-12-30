package CPU_TEST.peripheral.Spi

import CPU_TEST.peripheral.Common.MmioRegs
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4.axilite._
import spinal.lib.bus.misc.BusSlaveFactory

case class SpiBus(ADDR_BASE: BigInt, spi: SpiPins, withInterrupt: Boolean)(busCtrl: BusSlaveFactory)
    extends Area {
  val core = SpiCore(spi, withInterrupt)
  private val reg = MmioRegs(ADDR_BASE, busCtrl)
  reg.waitWrite(0x00, reg.strb.orR && core.ctrlBlocked)
  reg.waitWrite(0x08, reg.strb.orR && !core.cr_data_ready())
  reg.rw(0x00, core.cr_ctrl)
  reg.rw(0x04, core.cr_clkdiv)
  // 任一字节有效即按完整 WDATA 启动主机或预装从机，不按接收值合并。
  reg.read(0x08, core.cr_data(reg.data, reg.writing(0x08, reg.strb.orR)))
  // 已被背压的读响应只属于原队列，切换模式清空 FIFO 后不能再弹新字。
  private val stale = RegInit(False)
  stale := False
  reg.onStall(0x08) { stale := stale || core.cr_mode_change() }
  reg.onPop(0x08, core.cr_data_valid()) { when(!stale) { core.cr_data_pop() } }
  reg.w1c(0x0c, core.cr_status)
  reg.rw(0x14, core.cr_irq_en)
  reg.w1c(0x18, core.cr_irq_pending)
  reg.rw(0x10, core.cr_timing)
  reg.read(0x1c, core.levels)
  reg.rw(0x20, core.cr_timeout)
  reg.read(0x24, core.checksums)
  reg.wo(0x24, core.clearCrc)
}

case class AxiLite4Spi(ADDR_BASE: BigInt, withInterrupt: Boolean = true,
                       assumeSimultaneousAwW: Boolean = true, withDmaAbort: Boolean = false) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val spi = SpiPins()
    val irq, dmaRx, dmaTx, clockBusy = out Bool()
    val dmaAbort = withDmaAbort generate (in Bool())
  }
  val registerBus = if (assumeSimultaneousAwW) io.axi
                    else io.axi.pipelined(aw = StreamPipe.FULL, w = StreamPipe.FULL)
  val bus = SpiBus(ADDR_BASE, io.spi, withInterrupt)(new AxiLite4SlaveFactory(registerBus, useWriteStrobes = true))
  if (withDmaAbort) bus.core.abortDma(io.dmaAbort)
  io.irq := bus.core.cr_irq()
  io.dmaRx := bus.core.cr_data_valid()
  io.dmaTx := bus.core.dmaTx
  io.clockBusy := bus.core.clockBusy
}

case class Axi4Spi(ADDR_BASE: BigInt, axiConfig: Axi4Config, withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(axiConfig))
    val spi = SpiPins()
    val irq = out Bool()
  }
  val bus = SpiBus(ADDR_BASE, io.spi, withInterrupt)(new Axi4SlaveFactory(io.axi))
  io.irq := bus.core.cr_irq()
}

case class Apb3Spi(ADDR_BASE: BigInt, apbConfig: Apb3Config, withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val apb = slave(Apb3(apbConfig))
    val spi = SpiPins()
    val irq = out Bool()
  }
  val bus = SpiBus(ADDR_BASE, io.spi, withInterrupt)(Apb3SlaveFactory(io.apb))
  io.irq := bus.core.cr_irq()
}
