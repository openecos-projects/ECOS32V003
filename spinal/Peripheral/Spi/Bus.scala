package CPU_TEST.peripheral.Spi

import CPU_TEST.peripheral.Common.{Dio, MmioRegs}
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4.axilite._
import spinal.lib.bus.misc.BusSlaveFactory

case class SpiPins() extends Bundle {
  val sck, csn, mosi, miso = Dio(1)
}

case class SpiBus(ADDR_BASE: BigInt, spi: SpiPins, timeoutCycles: Int, withInterrupt: Boolean)(busCtrl: BusSlaveFactory)
    extends Area {
  val core = SpiCore(spi, timeoutCycles, withInterrupt)
  private val reg = MmioRegs(ADDR_BASE, busCtrl)
  reg.waitWrite(0x00, reg.strb.orR && !core.cr_data_ready())
  reg.waitWrite(0x08, reg.strb.orR && !core.cr_data_ready())
  reg.rw(0x00, core.cr_ctrl)
  reg.rw(0x04, core.cr_clkdiv)
  // 任一字节有效即发送完整 WDATA，不按接收值合并。
  reg.read(0x08, core.cr_data(reg.data, reg.writing(0x08, reg.strb.orR)))
  reg.w1c(0x0c, core.cr_status)
  busCtrl.read(core.cr_version(reg.data, False), ADDR_BASE + 0x10)
  reg.rw(0x14, core.cr_irq_en)
  reg.w1c(0x18, core.cr_irq_pending)
}

case class AxiLite4Spi(ADDR_BASE: BigInt, timeoutCycles: Int = 100000, withInterrupt: Boolean = true,
                       assumeSimultaneousAwW: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val spi = SpiPins()
    val irq = out Bool()
  }
  val registerBus = if (assumeSimultaneousAwW) io.axi
                    else io.axi.pipelined(aw = StreamPipe.FULL, w = StreamPipe.FULL)
  val bus = SpiBus(ADDR_BASE, io.spi, timeoutCycles, withInterrupt)(new AxiLite4SlaveFactory(registerBus, useWriteStrobes = true))
  io.irq := bus.core.cr_irq()
}

case class Axi4Spi(ADDR_BASE: BigInt, axiConfig: Axi4Config, timeoutCycles: Int = 100000,
                   withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(axiConfig))
    val spi = SpiPins()
    val irq = out Bool()
  }
  val bus = SpiBus(ADDR_BASE, io.spi, timeoutCycles, withInterrupt)(new Axi4SlaveFactory(io.axi))
  io.irq := bus.core.cr_irq()
}

case class Apb3Spi(ADDR_BASE: BigInt, apbConfig: Apb3Config, timeoutCycles: Int = 100000,
                   withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val apb = slave(Apb3(apbConfig))
    val spi = SpiPins()
    val irq = out Bool()
  }
  val bus = SpiBus(ADDR_BASE, io.spi, timeoutCycles, withInterrupt)(Apb3SlaveFactory(io.apb))
  io.irq := bus.core.cr_irq()
}
