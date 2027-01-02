package CPU_TEST.peripheral.Uart

import CPU_TEST.peripheral.Common.MmioRegs
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb.{Apb3, Apb3Config, Apb3SlaveFactory}
import spinal.lib.bus.amba4.axi.{Axi4, Axi4Config, Axi4SlaveFactory}
import spinal.lib.bus.amba4.axilite.{AxiLite4, AxiLite4SlaveFactory}
import spinal.lib.bus.misc.BusSlaveFactory

case class UartBus(ADDR_BASE: BigInt, dio: AxiUartIo, driverCfg: UartDriverConfig = UartDriverConfig(),
                   withInterrupt: Boolean = true, compact: Boolean = false)(busCtrl: BusSlaveFactory) extends Area {
  val core = UartCore(dio, driverCfg, withInterrupt, compact)
  private val reg = MmioRegs(ADDR_BASE, busCtrl, readWidth = 16)
  reg.rw(0x00, core.cr_clkdiv)
  private val rx = core.cr_data(reg.data, reg.writing(0x04, reg.strb(0)))
  reg.read(0x08, core.cr_status(reg.data, False))
  if (compact) {
    reg.waitWrite(0x04, reg.strb(0) && !core.cr_data_ready())
    reg.readBlocking(0x04, rx, core.cr_data_valid()) { core.cr_data_pop() }
  } else {
    reg.read(0x04, rx)
    reg.onPop(0x04, core.cr_data_valid()) { core.cr_data_pop() }
    reg.rw(0x0c, core.cr_irq_en)
    reg.w1c(0x10, core.cr_irq_pending)
    reg.rw(0x14, core.cr_format)
    reg.rw(0x18, core.cr_fraction)
    reg.rw(0x1c, core.cr_water)
    reg.wo(0x20, core.requestBreak)
  }
}

/** 独立精简版：三个寄存器，DATA 阻塞读写，无 irq 端口。整机使用 AxiLite4Uart。 */
case class AxiLiteUart(ADDR_BASE: BigInt) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val dio = AxiUartIo()
  }
  val bus = UartBus(ADDR_BASE, io.dio, compact = true)(new AxiLite4SlaveFactory(io.axi, useWriteStrobes = true))
}

case class AxiLite4Uart(ADDR_BASE: BigInt, driverCfg: UartDriverConfig = UartDriverConfig(),
                        withInterrupt: Boolean = true, assumeSimultaneousAwW: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val dio = AxiUartIo()
    val irq, dmaRx, dmaTx, clockBusy = out Bool()
  }
  val registerBus = if (assumeSimultaneousAwW) io.axi
                    else io.axi.pipelined(aw = StreamPipe.FULL, w = StreamPipe.FULL)
  val bus = UartBus(ADDR_BASE, io.dio, driverCfg, withInterrupt)(new AxiLite4SlaveFactory(registerBus, useWriteStrobes = true))
  io.irq := bus.core.cr_irq()
  io.dmaRx := bus.core.cr_data_valid()
  io.dmaTx := bus.core.cr_data_ready()
  io.clockBusy := bus.core.clockBusy
}

case class Axi4Uart(ADDR_BASE: BigInt, axiConfig: Axi4Config, driverCfg: UartDriverConfig = UartDriverConfig(),
                    withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(axiConfig))
    val dio = AxiUartIo()
    val irq = out Bool()
  }
  val bus = UartBus(ADDR_BASE, io.dio, driverCfg, withInterrupt)(Axi4SlaveFactory(io.axi))
  io.irq := bus.core.cr_irq()
}

case class Apb3Uart(ADDR_BASE: BigInt, apbConfig: Apb3Config, driverCfg: UartDriverConfig = UartDriverConfig(),
                    withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val apb = slave(Apb3(apbConfig))
    val dio = AxiUartIo()
    val irq = out Bool()
  }
  val bus = UartBus(ADDR_BASE, io.dio, driverCfg, withInterrupt)(Apb3SlaveFactory(io.apb))
  io.irq := bus.core.cr_irq()
}
