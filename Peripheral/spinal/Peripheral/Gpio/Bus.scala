package CPU_TEST.peripheral.Gpio

import CPU_TEST.peripheral.Common.{Dio, MmioRegs}
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb.{Apb3, Apb3Config, Apb3SlaveFactory}
import spinal.lib.bus.amba4.axi.{Axi4, Axi4Config, Axi4SlaveFactory}
import spinal.lib.bus.amba4.axilite.{AxiLite4, AxiLite4SlaveFactory}
import spinal.lib.bus.misc.BusSlaveFactory

case class GpioBus(base: BigInt, pins: Dio, withInterrupt: Boolean)(bus: BusSlaveFactory) extends Area {
  require(pins.len >= 1 && pins.len <= 32)
  require(base + 0x40 <= (BigInt(1) << bus.readAddress().getWidth))
  val core = GpioCore(pins, withInterrupt)
  private val reg = MmioRegs(base, bus, readWidth = pins.len.max(16))
  reg.rw(0x00, core.cr_data_out)
  reg.read(0x04, core.cr_data_in())
  reg.rw(0x08, core.cr_output_enable)
  reg.wo(0x0c, core.cr_data_set)
  reg.wo(0x10, core.cr_data_clr)
  if (withInterrupt) {
    reg.w1c(0x14, core.cr_rise_flag)
    reg.w1c(0x18, core.cr_fall_flag)
    reg.rw(0x1c, core.cr_int_rise)
    reg.rw(0x20, core.cr_int_fall)
    reg.rw(0x34, core.highLevel)
    reg.rw(0x38, core.lowLevel)
  }
  reg.wo(0x24, core.toggle)
  reg.rw(0x28, core.openDrain)
  reg.rw(0x2c, core.debounce)
  reg.rw(0x30, core.div)
  reg.wo(0x3c, core.lock)
  reg.read(0x3c, core.locked)
}

case class AxiLite4Gpio(addrBase: BigInt, gpioLen: Int, withInterrupt: Boolean = true,
                        assumeSimultaneousAwW: Boolean = true, withEvents: Boolean = false) extends Component {
  require(!withEvents || withInterrupt)
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val dio = Dio(gpioLen)
    val irq = withInterrupt generate out(Bool())
    val rise, fall = withEvents generate out(Bits(gpioLen bits))
  }
  val port = if (assumeSimultaneousAwW) io.axi
             else io.axi.pipelined(aw = StreamPipe.FULL, w = StreamPipe.FULL)
  val bus = GpioBus(addrBase, io.dio, withInterrupt)(new AxiLite4SlaveFactory(port, useWriteStrobes = true))
  if (withInterrupt) io.irq := bus.core.cr_irq()
  if (withEvents) { io.rise := bus.core.eventRise; io.fall := bus.core.eventFall }
}

case class Axi4Gpio(addrBase: BigInt, gpioLen: Int, axiConfig: Axi4Config,
                    withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(axiConfig))
    val dio = Dio(gpioLen)
    val irq = withInterrupt generate out(Bool())
  }
  val bus = GpioBus(addrBase, io.dio, withInterrupt)(Axi4SlaveFactory(io.axi))
  if (withInterrupt) io.irq := bus.core.cr_irq()
}

case class Apb3Gpio(addrBase: BigInt, gpioLen: Int, apbConfig: Apb3Config,
                    withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val apb = slave(Apb3(apbConfig))
    val dio = Dio(gpioLen)
    val irq = withInterrupt generate out(Bool())
  }
  val bus = GpioBus(addrBase, io.dio, withInterrupt)(Apb3SlaveFactory(io.apb))
  if (withInterrupt) io.irq := bus.core.cr_irq()
}

/** 兼容原有双参数入口及无 IRQ 的端口，不增加硬件包装层。 */
object AxiLiteGpio {
  def apply(ADDR_BASE: BigInt, GpioLen: Int, withInterrupt: Boolean = false): AxiLite4Gpio =
    AxiLite4Gpio(ADDR_BASE, GpioLen, withInterrupt).setDefinitionName("AxiLiteGpio")
}
