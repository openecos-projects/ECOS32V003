package CPU_TEST.Soc

import CPU_TEST.BlackBox.Ecos32Core
import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Atim.AxiLite4Atim
import CPU_TEST.peripheral.Common.Dio
import CPU_TEST.peripheral.Dma.DmaController
import CPU_TEST.peripheral.Flash.{AxiFlash, AxiFlashIo}
import CPU_TEST.peripheral.Gpio.AxiLiteGpio
import CPU_TEST.peripheral.Gtim.AxiLite4Gtim
import CPU_TEST.peripheral.I2c.AxiLite4I2c
import CPU_TEST.peripheral.Mux.AxiLite4Mux
import CPU_TEST.peripheral.Mux.MuxConfig
import CPU_TEST.peripheral.Psram.{AxiPsram, AxiPsramIo}
import CPU_TEST.peripheral.Spi.AxiLite4Spi
import CPU_TEST.peripheral.Uart.AxiLite4Uart
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4.axilite.AxiLite4Utils._
import spinal.lib.bus.misc.SizeMapping

/** The optional second initiator port is only exposed by the integration test top. */
case class Soc(gpioLen: Int = 16, withTestMaster: Boolean = false) extends Component {
  require(gpioLen >= 1 && gpioLen <= 32)
  noIoPrefix()
  val io = new Bundle {
    val flash = AxiFlashIo()
    val psram = AxiPsramIo()
    val gpio = Dio(gpioLen)
    val dma = withTestMaster generate slave(Axi4(SystemMap.initiator))
  }

  import SystemMap.{flash, psram, mmio}
  val flashCtrl = AxiFlash(flash.base, flash.size)
  val psramCtrl = AxiPsram(psram.base, psram.size)
  io.flash <> flashCtrl.io.dio
  io.psram <> psramCtrl.io.dio

  val gpioBase = mmio.base.toLong
  val uartBase = 0x40001000L
  val muxBase  = 0x40003000L
  val gtimBase = SystemMap.gtimBase
  val spiBase  = 0x40005000L
  val i2cBase  = 0x40006000L
  // Leave 0x40007000 free for SysTick.
  val atimBase = SystemMap.atimBase
  val gpioCtrl = AxiLiteGpio(gpioBase, gpioLen, withInterrupt = true)
  val uartCtrl = AxiLite4Uart(uartBase)
  // Append RX after I2C to keep the existing timer/SPI/I2C function numbers.
  private val uartRxSlot = gpioLen + 12
  // Unrouted UART RX and active-low SPI slave CSN must both idle high.
  private val spiCsnSlot = gpioLen + 7
  private val legacyDisconnect = 32.max(uartRxSlot + 1)
  private val atimSlot = legacyDisconnect + 1
  val ioMux = AxiLite4Mux(muxBase, MuxConfig(pinCount = gpioLen,
    functionCount = atimSlot + 9, disconnectedHigh = Set(uartRxSlot, spiCsnSlot),
    reservedOutput = Some(legacyDisconnect)))
  val gtim = AxiLite4Gtim(gtimBase, assumeSimultaneousAwW = true, withCascade = true)
  val atim = AxiLite4Atim(atimBase, withCascade = true)
  val spi = AxiLite4Spi(spiBase, withDmaAbort = !withTestMaster)
  val i2c = AxiLite4I2c(i2cBase)

  val cpu = Ecos32Core()
  cpu.io.clint_sip := False
  cpu.io.clint_tip := False
  val atimIrq = atim.io.irqBreak || atim.io.irqUpdate || atim.io.irqCC || atim.io.irqTriggerCom
  val dma = if (withTestMaster) None else Some(DmaController())
  val dmaIrq = dma.map(_.io.irq.orR).getOrElse(False)
  cpu.io.plic_eip := gpioCtrl.io.irq || uartCtrl.io.irq || gtim.io.irq || spi.io.irq || i2c.io.irq || atimIrq || dmaIrq
  // Register both directions so even reciprocal trigger configurations have no combinational loop.
  gtim.io.itr := B"000" ## (RegNext(atim.io.trgo) init False)
  atim.io.itr := B"000" ## (RegNext(gtim.io.trgo) init False)
  gtim.io.cascade.itr0IsPulse := RegNext(atim.io.cascade.trgoIsPulse) init False
  atim.io.cascade.itr0IsPulse := RegNext(gtim.io.cascade.trgoIsPulse) init False
  val fabric = MemoryFabric()
  cpu.connect(fabric.io.m(0))
  if (withTestMaster) io.dma >> fabric.io.m(1)
  dma.foreach { d =>
    d.io.mem >> fabric.io.m(1)
    spi.io.dmaAbort := d.io.spiAbort
    val spiTx = spi.io.dmaTx && !(d.io.spiRxEnabled && spi.io.dmaRx)
    d.io.captureLost := atim.io.dmaOver ## gtim.io.dmaOver
    d.io.requests := B(0,12 bits) ## atim.io.dmaTrigger ## atim.io.dmaCom ## atim.io.dmaCapture ##
      atim.io.dmaUpdate ## gtim.io.dmaTrigger ## gtim.io.dmaCapture ## gtim.io.dmaUpdate ##
      i2c.io.dmaTx ## i2c.io.dmaRx ## spiTx ## spi.io.dmaRx ## uartCtrl.io.dmaTx ## uartCtrl.io.dmaRx ## False
  }
  fabric.port(flash) >> flashCtrl.io.axi
  fabric.port(psram) >> psramCtrl.io.axi

  // Decode the full address, including holes. The two decoders supply DECERR on misses.
  val peripherals = Seq(gpioBase -> gpioCtrl.io.axi, uartBase -> uartCtrl.io.axi,
    muxBase -> ioMux.io.axi, gtimBase -> gtim.io.axi, spiBase -> spi.io.axi, i2cBase -> i2c.io.axi,
    atimBase -> atim.io.axi) ++ dma.map(d => SystemMap.dmaBase -> d.io.axi)
  // Share a single burst splitter. Downstream there are no IDs or burst lengths;
  // the Lite adapters at each leaf only translate channel fields, with no FIFOs.
  val mmioR = Axi4Unburster(Axi4IdRemover(fabric.port(mmio).toReadOnly()), 1, 1)
  val mmioW = Axi4Unburster(Axi4IdRemover(fabric.port(mmio).toWriteOnly()), 1, 1)
  val windows = peripherals.map(p => SizeMapping(p._1, 0x1000))
  val liteReads = Axi4ReadOnlyDecoder(mmioR.config, windows, pendingMax = 1)
  val liteWrites = Axi4WriteOnlyDecoder(mmioW.config, windows, pendingMax = 1)
  mmioR >> liteReads.io.input
  mmioW >> liteWrites.io.input
  for (((_, port), index) <- peripherals.zipWithIndex) {
    port << liteReads.io.outputs(index).toLite()
    port << liteWrites.io.outputs(index).toLite()
  }

  // Each slot selects its input independently of the pad output/enable pair.
  private def route(slot: Int, pins: Dio, bit: Int = 0): Unit = {
    val f = ioMux.io.function(slot)
    f.o(0) := pins.o(bit)
    f.oen(0) := pins.oen(bit)
    pins.i(bit) := f.i(0)
  }
  private def release(slot: Int): Unit = {
    ioMux.io.function(slot).o := 0
    ioMux.io.function(slot).oen := 0
  }
  for (i <- 0 until gpioLen) route(i, gpioCtrl.io.dio, i)
  route(gpioLen, uartCtrl.io.dio.tx)
  route(uartRxSlot, uartCtrl.io.dio.rx)
  for (i <- 0 until 4) route(gpioLen + 1 + i, gtim.io.dio, i)
  release(gpioLen + 5)
  gtim.io.etr := ioMux.io.function(gpioLen + 5).i(0)
  val serial = Seq(spi.io.spi.sck, spi.io.spi.csn, spi.io.spi.mosi, spi.io.spi.miso,
                   i2c.io.i2c.scl, i2c.io.i2c.sda)
  for ((pins, i) <- serial.zipWithIndex) route(gpioLen + 6 + i, pins)
  for (i <- uartRxSlot + 1 until atimSlot) release(i)
  for (i <- 0 until 4) route(atimSlot + i, atim.io.ch, i)
  for (i <- 0 until 3) {
    val f = ioMux.io.function(atimSlot + 4 + i)
    f.o(0) := atim.io.chN(i)
    f.oen(0) := atim.io.chNOe(i)
  }
  release(atimSlot + 7)
  release(atimSlot + 8)
  atim.io.etr := ioMux.io.function(atimSlot + 7).i(0)
  atim.io.bkin := ioMux.io.function(atimSlot + 8).i(0)

  io.gpio <> ioMux.io.pad
}

object GenerateSoc extends App {
  Sys.spinalConfig.generateVerilog(Soc())
}

object GenerateFabricTest extends App {
  Sys.spinalConfig.generateVerilog(Soc(withTestMaster = true).setDefinitionName("SocWithMaster"))
  Sys.spinalConfig.generateVerilog(SystemFabric())
  Sys.spinalConfig.generateVerilog(MemoryFabric())
}
