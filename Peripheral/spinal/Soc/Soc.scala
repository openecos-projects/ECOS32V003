package CPU_TEST.Soc

import CPU_TEST.BlackBox.{DarchInterrupts, Ecos32Core}
import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Atim.AxiLite4Atim
import CPU_TEST.peripheral.Common.Dio
import CPU_TEST.peripheral.Crc.{AxiLite4Crc, CrcMap}
import CPU_TEST.peripheral.Dma.DmaController
import CPU_TEST.peripheral.Flash.{AxiFlash, AxiFlashIo, FlashProgram}
import CPU_TEST.peripheral.Gpio.AxiLite4Gpio
import CPU_TEST.peripheral.Event.{AxiLite4Event, EventMap}
import CPU_TEST.peripheral.Gtim.{AxiLite4Gtim, GtimConfig}
import CPU_TEST.peripheral.Exti.AxiLite4Exti
import CPU_TEST.peripheral.I2c.AxiLite4I2c
import CPU_TEST.peripheral.Iwdg.{AxiLite4Iwdg, IwdgMap}
import CPU_TEST.peripheral.SysControl.{AxiLite4SysInfo,AxiLite4SysTick}
import CPU_TEST.peripheral.Rtc.AxiLite4Rtc
import CPU_TEST.peripheral.Bkp.AxiLite4Bkp
import CPU_TEST.peripheral.Pwr.AxiLite4Pwr
import CPU_TEST.peripheral.Adc.AxiLite4Adc
import CPU_TEST.peripheral.Touch.AxiLite4Touch
import CPU_TEST.peripheral.Usb.AxiLite4Usb
import CPU_TEST.peripheral.Mux.AxiLite4Mux
import CPU_TEST.peripheral.Spi.AxiLite4Spi
import CPU_TEST.peripheral.Rcc.{AxiLite4Rcc, RccMap, RccPort}
import CPU_TEST.peripheral.Wwdg.{AxiLite4Wwdg, WwdgMap}
import CPU_TEST.peripheral.Uart.AxiLite4Uart
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4.axilite.AxiLite4Utils._
import spinal.lib.bus.misc.SizeMapping

/** The optional second initiator port is only exposed by the integration test top. */
case class Soc(withTestMaster: Boolean = false, frameClock: Boolean = false,
               externalLsi: Boolean = false, uid: Option[BigInt] = None,
               withFrontends: Boolean = false, standalone: Boolean = false,
               bootImage: Option[Seq[BigInt]] = None, pipelineMmio: Boolean = false,
               registerPwmCompare: Boolean = false) extends Component {
  require(!standalone || (!frameClock && !withTestMaster && externalLsi))
  private val dedicatedInputs = frameClock || standalone
  require(!withFrontends || (!frameClock && !withTestMaster), "Analog/PHY adapters require the full DMA verification top")
  require(!frameClock || !externalLsi, "MPC only supplies the slot clock")
  val gpioLen = 40
  private val gateCount = if (withFrontends) 20 else 17
  noIoPrefix()
  val io = new Bundle {
    val flash = AxiFlashIo()
    val gpio = Dio(gpioLen)
    val boot0, tamper = in Bool()
    val lsi = externalLsi generate (in Bool())
    val afe = withFrontends generate new Bundle {
      val adcStart, touchStart, txValid = out Bool()
      val adcChannel, touchChannel = out UInt(4 bits)
      val adcTag, touchTag = out UInt(8 bits)
      val adcResponseTag, touchResponseTag = in UInt(8 bits)
      val adcResetn, touchResetn, usbResetn = out Bool()
      val adcValid, touchValid, rxActive, rxValid, rxError, busReset, txReady = in Bool()
      val adcSample = in Bits(12 bits)
      val touchSample = in Bits(16 bits)
      val rxData = in Bits(8 bits)
      val txData = out Bits(8 bits)
    }
    val bkin = dedicatedInputs generate (in Bool())
    val slaveCsn = dedicatedInputs generate (in Bool())
    val slaveCsn2 = dedicatedInputs generate (in Bool())
    val nrstn, pllMode = standalone generate (in Bool())
    val padActive = standalone generate (out Bool())
    val dma = withTestMaster generate slave(Axi4(SystemMap.initiator))
  }

  val resetn = ClockDomain.current.readResetWire
  val rcc = AxiLite4Rcc(withPllControl = !dedicatedInputs, gateCount = gateCount, withIwdg=true, withStrap=standalone)
  if (standalone) {
    rcc.io.pllMode := io.pllMode
    io.padActive := rcc.io.systemResetn
  }
  // Cold reset only: the request survives the system reset it causes.
  val watchdogRequest = RegInit(False)
  rcc.io.watchdogReset := watchdogRequest
  rcc.io.externalReset := (if (standalone) !io.nrstn else False)
  rcc.io.pllLock := False
  rcc.io.cpuIdle := False
  // Sample during the RCC release guard. Freeze before the first CPU request.
  val bootSync = BufferCC(io.boot0, init = False, bufferDepth = 2)
  val bootRom = RegNextWhen(bootSync, !rcc.io.systemResetn) init False
  val sys = ClockDomain.current.copy(reset = rcc.io.systemResetn)
  private val context = sys.push()
  private val domains = Array.tabulate(gateCount) { i =>
    sys.copy(clock = rcc.io.clocks(i), reset = rcc.io.resetnOut(i)).setSynchronousWith(sys)
  }
  for (i <- domains.indices; j <- 0 until i) domains(i).setSynchronousWith(domains(j))
  import SystemMap.{flash, mmio}
  val flashCtrl = AxiFlash(flash.base, flash.size, withIsp = true, safeXip = standalone)
  flashCtrl.io.isp := bootRom
  io.flash <> flashCtrl.io.dio

  val gpioBase = mmio.base.toLong
  val uartBase = 0x40001000L
  val muxBase  = 0x40003000L
  val gtimBase = SystemMap.gtimBase
  val spiBase  = 0x40005000L
  val i2cBase  = 0x40006000L
  val systick = AxiLite4SysTick()
  val info = AxiLite4SysInfo(uidValid=uid.nonEmpty, uid=uid.getOrElse(BigInt(0)),
    externalLsi=externalLsi, withFrontends=withFrontends)
  val iwdg = AxiLite4Iwdg(externalLsi)
  if (externalLsi) iwdg.io.lsi := io.lsi
  iwdg.io.coldResetn := resetn
  rcc.io.iwdgReset := iwdg.io.trip
  val atimBase = SystemMap.atimBase
  val gpioCtrl = domains(RccMap.Gpio)(AxiLite4Gpio(gpioBase, 16, withInterrupt = true, withEvents = true).setDefinitionName("AxiLiteGpio"))
  val gpioB = domains(8)(AxiLite4Gpio(Resources.gpioB, 16, withEvents = true))
  val gpioC = domains(9)(AxiLite4Gpio(Resources.gpioC, 8, withEvents = true))
  val exti = domains(10)(AxiLite4Exti())
  val uartCtrl = domains(RccMap.Uart)(AxiLite4Uart(uartBase))
  // Append RX after I2C to keep the existing timer/SPI/I2C function numbers.
  private val uartRxSlot = 28
  // Unrouted UART RX and active-low SPI slave CSN must both idle high.
  private val spiCsnSlot = 23
  private val atimSlot = 33
  private val routes = Resources.mux(gpioLen, expanded=true)
  val ioMux = domains(RccMap.Matrix)(AxiLite4Mux(muxBase, routes))
  private val timerConfig = GtimConfig(registerPwmCompare = registerPwmCompare)
  val gtim = domains(RccMap.Gtim)(AxiLite4Gtim(gtimBase, timerConfig, assumeSimultaneousAwW = true, withCascade = true))
  val atim = domains(RccMap.Atim)(AxiLite4Atim(atimBase, withCascade = true))
  val spi = domains(RccMap.Spi)(AxiLite4Spi(spiBase, withDmaAbort = !withTestMaster))
  val i2c = domains(RccMap.I2c)(AxiLite4I2c(i2cBase))

  val uart2 = domains(Resources.uart2.gate)(AxiLite4Uart(Resources.uart2.address))
  val uart3 = domains(Resources.uart3.gate)(AxiLite4Uart(Resources.uart3.address))
  val spi2 = domains(Resources.spi2.gate)(AxiLite4Spi(Resources.spi2.address, withDmaAbort = !withTestMaster))
  val i2c2 = domains(Resources.i2c2.gate)(AxiLite4I2c(Resources.i2c2.address))
  val gtim2 = domains(Resources.gtim2.gate)(AxiLite4Gtim(Resources.gtim2.address, timerConfig, assumeSimultaneousAwW=true, withCascade=true))
  val gtim3 = domains(Resources.gtim3.gate)(AxiLite4Gtim(Resources.gtim3.address, timerConfig, assumeSimultaneousAwW=true, withCascade=true))
  // Keep the MMIO interfaces on the system domain. Only RTC state and
  // backup data survive warm reset. The Frame provides no VBAT or PVD.
  val pwr = AxiLite4Pwr()
  val rtc = AxiLite4Rtc(externalLsi)
  val bkp = AxiLite4Bkp()
  if (externalLsi) rtc.io.lsi := io.lsi
  rtc.io.coldResetn := resetn
  bkp.io.coldResetn := resetn
  rtc.io.dbp := pwr.io.dbp
  bkp.io.dbp := pwr.io.dbp
  rtc.io.backupReset := pwr.io.backupReset
  bkp.io.backupReset := pwr.io.backupReset
  bkp.io.tamper := io.tamper
  bkp.io.second := rtc.io.second
  bkp.io.calClock := rtc.io.calClock
  bkp.io.alarm := rtc.io.alarm
  val wwdg = AxiLite4Wwdg()
  val crc = AxiLite4Crc()
  watchdogRequest := wwdg.io.trip
  val cpu = Ecos32Core()
  val irq = DarchInterrupts()
  val dma = if (withTestMaster) None else Some(domains(RccMap.Dma)(DmaController(expanded=true, withAdc=withFrontends)))
  val dmaIrqs = dma.map(_.io.irq).getOrElse(B(0,8 bits))
  // IDs 1..5 serial/GPIO/timer, 6..9 ATIM, 10..17 DMA, 18 WWDG. ID 0 is reserved.
  val groups = IrqGroups()
  val legacyIrqs = wwdg.io.irq ## dmaIrqs ## atim.io.irqTriggerCom ## atim.io.irqCC ##
    atim.io.irqUpdate ## atim.io.irqBreak ## i2c.io.irq ## spi.io.irq ##
    gtim.io.irq ## uartCtrl.io.irq ## gpioCtrl.io.irq ## False
  val highIrqs = gpioC.io.irq ## gpioB.io.irq ## systick.io.irq ## groups.io.irq
  val extraIrqs = gtim3.io.irq ## gtim2.io.irq ## i2c2.io.irq ## spi2.io.irq ## uart3.io.irq ## uart2.io.irq
  irq.io.sources := highIrqs ## extraIrqs ## legacyIrqs
  cpu.io.clint_sip := irq.io.sip
  cpu.io.clint_tip := irq.io.tip
  cpu.io.plic_eip := irq.io.eip
  pwr.io.wakeSources := systick.io.irq ## irq.io.tip ## irq.io.sip ## irq.io.eip ##
    bkp.io.tamperFlag ## rtc.io.alarm ## rtc.io.irq ## exti.io.wake
  pwr.io.cpuIdle := False
  pwr.io.powerGood := True
  pwr.io.pvdLow := False
  rcc.io.wake := irq.io.eip || irq.io.sip || irq.io.tip || exti.io.wake || pwr.io.wake
  rcc.io.dmaActive := dma.map(_.io.clockBusy).getOrElse(False)
  val matrix = AxiLite4Event(expanded=true, withExti=true)
  val adapters = if (withFrontends) Some(new Area {
    val adc = domains(17)(AxiLite4Adc())
    val touch = domains(18)(AxiLite4Touch())
    val usb = domains(19)(AxiLite4Usb())
    val pins = io.afe
    pins.adcResetn := rcc.io.resetnOut(17)
    pins.touchResetn := rcc.io.resetnOut(18)
    pins.usbResetn := rcc.io.resetnOut(19)
    pins.adcTag := adc.io.tag
    pins.touchTag := touch.io.tag
    adc.io.responseTag := pins.adcResponseTag
    touch.io.responseTag := pins.touchResponseTag
    adc.io.trigger := matrix.io.events(4)
    adc.io.valid := pins.adcValid
    adc.io.sample := pins.adcSample
    pins.adcStart := adc.io.start
    pins.adcChannel := adc.io.channel
    touch.io.valid := pins.touchValid
    touch.io.sample := pins.touchSample
    pins.touchStart := touch.io.start
    pins.touchChannel := touch.io.channel
    usb.io.txReady := pins.txReady
    usb.io.rxActive := pins.rxActive
    usb.io.rxValid := pins.rxValid
    usb.io.rxError := pins.rxError
    usb.io.busReset := pins.busReset
    usb.io.rxData := pins.rxData
    pins.txValid := usb.io.txValid
    pins.txData := usb.io.txData
    val busy = usb.io.busy ## touch.io.busy ## adc.io.busy
    val irqs = False ## usb.io.irq ## touch.io.irq ## adc.io.irq
  }) else None
  val extraBusy = i2c2.io.clockBusy ## spi2.io.clockBusy ## uart3.io.clockBusy ## uart2.io.clockBusy
  val serialBusy = uartCtrl.io.clockBusy || spi.io.clockBusy || i2c.io.clockBusy || extraBusy.orR
  pwr.io.dmaBusy := rcc.io.dmaActive
  pwr.io.serialBusy := adapters.map(a => serialBusy || a.busy.orR).getOrElse(serialBusy)
  pwr.io.outputsEnabled := atim.io.outputsEnabled
  val keepLow = atim.io.outputsEnabled ## i2c.io.clockBusy ## spi.io.clockBusy ## False ## False ##
    rcc.io.dmaActive ## uartCtrl.io.clockBusy ## False
  val keepDigital = B"00" ## extraBusy ## B"000" ## keepLow
  rcc.io.keepRunning := adapters.map(a => a.busy ## keepDigital).getOrElse(keepDigital)
  rcc.io.resetBlock := ((atim.io.outputsEnabled || serialBusy) ## B(0,3 bits)).resized
  // Register both directions so even reciprocal trigger configurations have no combinational loop.
  // A frozen pulse must not turn into an event on every reference-clock edge.
  val fromAtim = atim.io.trgo && (!atim.io.cascade.trgoIsPulse || rcc.io.running(RccMap.Atim))
  val fromGtim = gtim.io.trgo && (!gtim.io.cascade.trgoIsPulse || rcc.io.running(RccMap.Gtim))
  def running(i: Int) = rcc.io.running(i) && rcc.io.resetnOut(i)
  val banks = Seq((gpioCtrl,0),(gpioB,8),(gpioC,9))
  val rises = Cat(banks.map { case (bank,i) => bank.io.rise.andMask(running(i)) })
  val falls = Cat(banks.map { case (bank,i) => bank.io.fall.andMask(running(i)) })
  exti.io.rise := rises
  exti.io.fall := falls
  groups.io.sources := adapters.map(_.irqs).getOrElse(B(0,4 bits)) ## pwr.io.irq ## bkp.io.irq ## rtc.io.alarm ## rtc.io.irq ##
    exti.io.irq ## False ## matrix.io.events
  matrix.io.exti := exti.io.events.andMask(RegNext(running(10)) init False)
  matrix.io.rise := rises
  matrix.io.fall := falls
  val extraTimers = Seq(gtim2,gtim3).zip(Resources.timers)
  val extraTrgo = extraTimers.map { case (timer,leaf) =>
    timer.io.trgo && (!timer.io.cascade.trgoIsPulse || running(leaf.gate))
  }
  matrix.io.trgo := extraTrgo(1) ## extraTrgo(0) ## fromAtim ## fromGtim
  matrix.io.pulseMode := gtim3.io.cascade.trgoIsPulse ## gtim2.io.cascade.trgoIsPulse ##
    atim.io.cascade.trgoIsPulse ## gtim.io.cascade.trgoIsPulse
  for (((timer,_),i) <- extraTimers.zipWithIndex) {
    timer.io.itr := B"00" ## matrix.io.events(5+i) ## (RegNext(fromAtim) init False)
    timer.io.cascade.itr0IsPulse := RegNext(atim.io.cascade.trgoIsPulse) init False
    timer.io.cascade.itr1IsPulse := True
  }
  gtim.io.itr := B"00" ## matrix.io.events(0) ## (RegNext(fromAtim) init False)
  atim.io.itr := B"00" ## matrix.io.events(1) ## (RegNext(fromGtim) init False)
  gtim.io.cascade.itr1IsPulse := True
  atim.io.cascade.itr1IsPulse := True
  gtim.io.cascade.itr0IsPulse := RegNext(atim.io.cascade.trgoIsPulse) init False
  atim.io.cascade.itr0IsPulse := RegNext(gtim.io.cascade.trgoIsPulse) init False
  val fabric = MemoryFabric(withInterrupts = true, bootImage = bootImage)
  fabric.io.irqBus >> irq.io.axi
  cpu.connect(fabric.io.m(0), bootRom)
  if (withTestMaster) io.dma >> fabric.io.m(1)
  dma.foreach { d =>
    d.io.mem >> fabric.io.m(1)
    spi.io.dmaAbort := d.io.spiAbort
    val spiTx = spi.io.dmaTx && !(d.io.spiRxEnabled && spi.io.dmaRx)
    // DMA event outputs are registers. Only consume them when their producer
    // actually advanced at the previous edge, including the first edge after wake.
    def fresh(i: Int) = RegNext(rcc.io.running(i) && rcc.io.resetnOut(i)) init False
    val aTick = fresh(RccMap.Atim)
    val gTick = fresh(RccMap.Gtim)
    val aEvents = atim.io.dmaTrigger ## atim.io.dmaCom ## atim.io.dmaCapture ## atim.io.dmaUpdate
    val gEvents = gtim.io.dmaTrigger ## gtim.io.dmaCapture ## gtim.io.dmaUpdate
    spi2.io.dmaAbort := d.io.spi2Abort
    val spi2Tx = spi2.io.dmaTx && !(d.io.spi2RxEnabled && spi2.io.dmaRx)
    val highSerial = i2c2.io.dmaTx ## i2c2.io.dmaRx ## spi2Tx ## spi2.io.dmaRx ##
      uart3.io.dmaTx ## uart3.io.dmaRx ## uart2.io.dmaTx ## uart2.io.dmaRx
    val extraEvents = extraTimers.map { case (timer,leaf) =>
      val valid = fresh(leaf.gate)
      ((timer.io.dmaTrigger ## timer.io.dmaCapture ## timer.io.dmaUpdate).andMask(valid), timer.io.dmaOver.andMask(valid))
    }
    d.io.captureLost := Cat(extraEvents.map(_._2)) ## atim.io.dmaOver.andMask(aTick) ## gtim.io.dmaOver.andMask(gTick)
    val reserved = adapters.map(a => B(0,11 bits) ## a.adc.io.dma).getOrElse(B(0,12 bits))
    d.io.requests := reserved ## Cat(extraEvents.map(_._1)) ## highSerial ##
      B(0,10 bits) ## matrix.io.events(3 downto 2) ## aEvents.andMask(aTick) ## gEvents.andMask(gTick) ##
      i2c.io.dmaTx ## i2c.io.dmaRx ## spiTx ## spi.io.dmaRx ## uartCtrl.io.dmaTx ## uartCtrl.io.dmaRx ## False
  }
  fabric.port(flash) >> flashCtrl.io.axi

  val extraLeaves = Resources.leaves.zip(Seq(uart2.io.axi,uart3.io.axi,spi2.io.axi,i2c2.io.axi,gtim2.io.axi,gtim3.io.axi))
    .map { case (leaf,port) => (leaf.gate,leaf.address,port) }
  // Decode the full address, including holes. The two decoders supply DECERR on misses.
  val leaves = Seq((RccMap.Gpio,gpioBase,gpioCtrl.io.axi), (RccMap.Uart,uartBase,uartCtrl.io.axi),
    (RccMap.Matrix,muxBase,ioMux.io.axi), (RccMap.Gtim,gtimBase,gtim.io.axi),
    (RccMap.Spi,spiBase,spi.io.axi), (RccMap.I2c,i2cBase,i2c.io.axi), (RccMap.Atim,atimBase,atim.io.axi),
    (8,Resources.gpioB,gpioB.io.axi), (9,Resources.gpioC,gpioC.io.axi), (10,Resources.exti,exti.io.axi)) ++
    extraLeaves ++ dma.map(d => (RccMap.Dma,SystemMap.dmaBase,d.io.axi)) ++
    adapters.toSeq.flatMap(a => Seq((17,Resources.adc,a.adc.io.axi), (18,Resources.touch,a.touch.io.axi),
      (19,Resources.usb,a.usb.io.axi)))
  // The unburster can consume a leaf response before the initiator accepts it.
  // Retain the addressed window through the upstream RLAST handshake as well.
  // Keep the wakeup bookkeeping and peripheral decoders on the same side of the slice.
  val shared = if (pipelineMmio) fabric.port(mmio).pipelined(
    ar = StreamPipe.FULL, aw = StreamPipe.FULL, w = StreamPipe.FULL,
    r = StreamPipe.FULL, b = StreamPipe.FULL) else fabric.port(mmio)
  val readPending = RegInit(False)
  val readPage = RegNextWhen(shared.ar.addr(17 downto 12), shared.ar.fire) init 0
  when(shared.r.fire && shared.r.last) { readPending := False }
  when(shared.ar.fire) { readPending := True }
  if (withTestMaster) rcc.io.access(RccMap.Dma) := False
  val peripherals = leaves.map { case (i,base,leaf) =>
    // Half-open byte ranges. ATIM and DMA implement their own error responses.
    val ranges = i match {
      case RccMap.Gpio | 8 | 9 => Seq(0 -> 0x40)
      case RccMap.Uart | 11 | 12 => Seq(0 -> 0x24)
      case RccMap.Matrix => Seq(0 -> (gpioLen*4), 0x100 -> (0x100+4*routes.functionCount),
        0x500 -> 0x508, 0x508 -> (0x508+4*((routes.functionCount+31)/32)), 0x528 -> 0x52c)
      case RccMap.Gtim | 15 | 16 => Seq(0 -> 0x44, 0x48 -> 0x50)
      case RccMap.Spi | 13 => Seq(0 -> 0x28)
      case RccMap.I2c | 14 => Seq(0 -> 0x18, 0x1c -> 0x30)
      case _ => Nil
    }
    val guard = new RccPort(leaf, rcc.io.running(i), rcc.io.resetnOut(i), ranges)
    val page = (base >> 12) & 63
    rcc.io.access(i) := guard.access || (readPending && readPage === page) ||
      (shared.ar.valid && shared.ar.addr(17 downto 12) === page)
    base -> guard.bus
  } :+ (RccMap.base -> rcc.io.axi) :+ (WwdgMap.base -> wwdg.io.axi) :+ (CrcMap.base -> crc.io.axi) :+
    (EventMap.base -> matrix.io.axi) :+ (FlashProgram.base -> flashCtrl.io.ctrl) :+
    (Resources.irqGroup -> groups.io.axi) :+ (Resources.page(7) -> systick.io.axi) :+
    (Resources.info -> info.io.axi) :+ (IwdgMap.base -> iwdg.io.axi) :+
    (Resources.rtc -> rtc.io.axi) :+ (Resources.bkp -> bkp.io.axi) :+ (Resources.pwr -> pwr.io.axi)
  require(peripherals.map(_._1).distinct.size == peripherals.size)
  require(peripherals.forall { case (base,_) => base % 4096 == 0 && base >= mmio.base && base <= mmio.end })
  // Share a single burst splitter. Downstream there are no IDs or burst lengths;
  // the Lite adapters at each leaf only translate channel fields, with no FIFOs.
  val mmioR = Axi4Unburster(Axi4IdRemover(shared.toReadOnly()), 1, 1)
  val mmioW = Axi4Unburster(Axi4IdRemover(shared.toWriteOnly()), 1, 1)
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
    // Slave CS releases MISO asynchronously. Keep CS off the MISO readback path.
    pins.i(bit) := (if (dedicatedInputs && slot == spiCsnSlot) io.slaveCsn
                    else if (dedicatedInputs && slot == Resources.spi2.slot+1) io.slaveCsn2 else f.i(0))
  }
  private def release(slot: Int): Unit = {
    ioMux.io.function(slot).o := 0
    ioMux.io.function(slot).oen := 0
  }
  for (((bank,_),index) <- banks.zipWithIndex; i <- 0 until bank.io.dio.len)
    route(Resources.gpioSlot(index*16+i),bank.io.dio,i)
  route(16, uartCtrl.io.dio.tx)
  route(uartRxSlot, uartCtrl.io.dio.rx)
  for (i <- 0 until 4) route(17 + i, gtim.io.dio, i)
  release(21)
  gtim.io.etr := ioMux.io.function(21).i(0)
  val serial = Seq(spi.io.spi.sck, spi.io.spi.csn, spi.io.spi.mosi, spi.io.spi.miso,
                   i2c.io.i2c.scl, i2c.io.i2c.sda)
  for ((pins, i) <- serial.zipWithIndex) route(22 + i, pins)
  route(uartRxSlot + 1, uartCtrl.io.dio.rts)
  route(uartRxSlot + 2, uartCtrl.io.dio.cts)
  route(uartRxSlot + 3, uartCtrl.io.dio.ck)
  for (i <- uartRxSlot + 4 until atimSlot) release(i)
  for (i <- 0 until 4) route(atimSlot + i, atim.io.ch, i)
  for (i <- 0 until 3) {
    val f = ioMux.io.function(atimSlot + 4 + i)
    f.o(0) := atim.io.chN(i)
    f.oen(0) := atim.io.chNOe(i)
  }
  for (i <- 0 until 3) route(atimSlot + 9 + i, spi.io.spi.extraCs, i)
  release(atimSlot + 7)
  release(atimSlot + 8)
  atim.io.etr := ioMux.io.function(atimSlot + 7).i(0)
  // A dedicated input breaks the possible pad -> BKIN -> PWM -> same pad loop.
  atim.io.bkin := (if (dedicatedInputs) io.bkin else ioMux.io.function(atimSlot + 8).i(0))

  for ((timer,leaf) <- extraTimers) {
    for (i <- 0 until 4) route(leaf.slot+i,timer.io.dio,i)
    release(leaf.slot+4)
    timer.io.etr := ioMux.io.function(leaf.slot+4).i(0)
  }
  for ((uart,leaf) <- Seq(uart2 -> Resources.uart2,uart3 -> Resources.uart3)) {
    val u = uart.io.dio
    for ((pin,i) <- Seq(u.tx,u.rx,u.rts,u.cts,u.ck).zipWithIndex) route(leaf.slot+i,pin)
  }
  val s = spi2.io.spi
  for ((pin,i) <- Seq(s.sck,s.csn,s.mosi,s.miso).zipWithIndex) route(Resources.spi2.slot+i,pin)
  for (i <- 0 until 3) route(Resources.spi2.slot+4+i,s.extraCs,i)
  route(Resources.i2c2.slot,i2c2.io.i2c.scl)
  route(Resources.i2c2.slot+1,i2c2.io.i2c.sda)
  val rtcPin = ioMux.io.function(Resources.rtcOutput)
  rtcPin.o(0) := bkp.io.rtcOut
  rtcPin.oen(0) := bkp.io.rtcOe
  io.gpio <> ioMux.io.pad
  context.restore()
}

object GenerateSoc extends App {
  Sys.spinalConfig.generateVerilog(Soc())
}

// Flash initialization delays and programming dividers depend on the actual slot clock.
object GenerateMpw extends App {
  Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(100 MHz),
    targetDirectory = "target/mpw/rtl").generateVerilog(Soc(externalLsi = true, standalone = true))
}

object GenerateMpwPipelined extends App {
  Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(100 MHz),
    targetDirectory = "target/mpw-pipelined/rtl").generateVerilog(
      Soc(externalLsi = true, standalone = true, pipelineMmio = true))
}

object GenerateMpwPwm extends App {
  val cfg = Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(100 MHz))
  cfg.copy(targetDirectory = "target/mpw-pwm/timer").generateVerilog(
    AxiLite4Gtim(0, GtimConfig(registerPwmCompare = true), assumeSimultaneousAwW = true, withCascade = true))
  cfg.copy(targetDirectory = "target/mpw-pwm/rtl").generateVerilog(
    Soc(externalLsi = true, standalone = true, pipelineMmio = true, registerPwmCompare = true))
}

object GenerateMpc extends App {
  for (mhz <- Seq(50, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"target/mpc/$mhz/rtl").generateVerilog(Soc(frameClock = true))
  }
}

// Match timing-dependent peripheral parameters to each firmware test clock.
object GenerateSocRegression extends App {
  for (mhz <- Seq(50, 80, 100)) {
    val cfg = Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"target/atim-soc/$mhz")
    cfg.generateVerilog(Soc())
    cfg.generateVerilog(Soc(withTestMaster = true).setDefinitionName("SocWithMaster"))
    if (mhz == 100) cfg.generateVerilog(Soc(externalLsi=true).setDefinitionName("SocWithLsi"))
  }
}

// Functional integration without a compiled ROM. Preserve existing macro-based targets.
object GenerateLogicBoot extends App {
  val bytes = java.nio.file.Files.readAllBytes(java.nio.file.Paths.get("target/logic-boot/boot/isp.bin"))
  require(bytes.nonEmpty && bytes.length <= 4096 && bytes.length % 4 == 0)
  val words = bytes.grouped(4).map(b => BigInt(1, b.reverse)).toVector
  Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(100 MHz),
    targetDirectory = "target/logic-boot/rtl").generateVerilog(
      Soc(standalone=true, externalLsi=true, bootImage=Some(words)))
}

object GenerateFrontendTest extends App {
  for (mhz <- Seq(50,80,100)) {
    val cfg = Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"target/frontend/$mhz")
    cfg.generateVerilog(Soc(withFrontends=true).setDefinitionName("SocWithFrontends"))
  }
}

object GenerateFabricTest extends App {
  Sys.spinalConfig.generateVerilog(Soc(withTestMaster = true).setDefinitionName("SocWithMaster"))
  Sys.spinalConfig.generateVerilog(SystemFabric())
  Sys.spinalConfig.generateVerilog(MemoryFabric())
}
