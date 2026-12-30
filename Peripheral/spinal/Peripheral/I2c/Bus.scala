package CPU_TEST.peripheral.I2c

import CPU_TEST.peripheral.Common.{Dio, MmioRegs}
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4.axilite._
import spinal.lib.bus.misc.BusSlaveFactory

case class I2cPins() extends Bundle {
  val scl = Dio(1)
  val sda = Dio(1)
}

/** 三种 32-bit 总线共享地址译码。只有写握手才拉高 write，CMD 等待期间没有副作用。 */
case class I2cBus(ADDR_BASE: BigInt, driverCfg: I2cDriverConfig, withInterrupt: Boolean)(busCtrl: BusSlaveFactory)
    extends Area {
  private val pins = I2cDriverIo()
  val core = I2cCore(pins, driverCfg, withInterrupt)
  def connect(io: I2cPins, irq: Bool): Unit = {
    io.scl.o := 0
    io.sda.o := 0
    io.scl.oen := pins.sclLow.asBits
    io.sda.oen := pins.sdaLow.asBits
    pins.sclIn := io.scl.i.asBool
    pins.sdaIn := io.sda.i.asBool
    irq := core.cr_irq()
  }

  private val reg = MmioRegs(ADDR_BASE, busCtrl)
  reg.rw(0x00, core.cr_ctrl)
  reg.rw(0x04, core.cr_clkdiv)
  reg.rw(0x08, core.cr_txdata)
  reg.waitWrite(0x0c, reg.strb(0) && !core.cr_cmd_ready())
  core.cr_cmd(reg.data, reg.writing(0x0c, reg.strb(0)))
  reg.w1c(0x10, core.cr_status)
  reg.read(0x14, core.cr_rxdata(reg.data, False))
  reg.onStall(0x14) { core.cr_rxdata_hold() }
  busCtrl.onRead(ADDR_BASE + 0x14) { core.cr_rxdata_pop() }
  reg.rw(0x1c, core.cr_irq_en)
  reg.w1c(0x20, core.cr_irq_pending)
  reg.rw(0x24, core.cr_ownaddr)
  reg.wo(0x28, core.cr_stream)
  reg.read(0x28, core.streamStatus)
  reg.read(0x2c, core.pec)
  reg.wo(0x2c, core.clearPec)
}

case class AxiLite4I2c(ADDR_BASE: BigInt, driverCfg: I2cDriverConfig = I2cDriverConfig(),
                       withInterrupt: Boolean = true, assumeSimultaneousAwW: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val i2c = I2cPins()
    val irq, dmaRx, dmaTx, clockBusy = out Bool()
  }
  val registerBus = if (assumeSimultaneousAwW) io.axi
                    else io.axi.pipelined(aw = StreamPipe.FULL, w = StreamPipe.FULL)
  val busCtrl = new AxiLite4SlaveFactory(registerBus, useWriteStrobes = true)
  val bus = I2cBus(ADDR_BASE, driverCfg, withInterrupt)(busCtrl)
  bus.connect(io.i2c, io.irq)
  io.dmaRx := bus.core.dmaRx
  io.dmaTx := bus.core.dmaTx
  io.clockBusy := bus.core.clockBusy
}

case class Axi4I2c(ADDR_BASE: BigInt, axiConfig: Axi4Config, driverCfg: I2cDriverConfig = I2cDriverConfig(),
                   withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(axiConfig))
    val i2c = I2cPins()
    val irq = out Bool()
  }
  val bus = I2cBus(ADDR_BASE, driverCfg, withInterrupt)(new Axi4SlaveFactory(io.axi))
  bus.connect(io.i2c, io.irq)
}

case class Apb3I2c(ADDR_BASE: BigInt, apbConfig: Apb3Config, driverCfg: I2cDriverConfig = I2cDriverConfig(),
                   withInterrupt: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val apb = slave(Apb3(apbConfig))
    val i2c = I2cPins()
    val irq = out Bool()
  }
  val bus = I2cBus(ADDR_BASE, driverCfg, withInterrupt)(Apb3SlaveFactory(io.apb))
  bus.connect(io.i2c, io.irq)
}
