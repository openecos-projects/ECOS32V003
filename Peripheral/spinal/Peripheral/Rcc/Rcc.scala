package CPU_TEST.peripheral.Rcc

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

object RccMap {
  val base = 0x40009000L
  val Gpio = 0
  val Uart = 1
  val Dma  = 2
  val Matrix = 3
  val Gtim = 4
  val Spi  = 5
  val I2c  = 6
  val Atim = 7
  val count = 8
  val resetKey = 0x52535401L
}

/** Transparent-low enable latch and AND inside the ICS55 integrated clock gate. */
case class RccGate() extends BlackBox {
  setBlackBoxName("CKGTX1_9TSVT")
  noIoPrefix()
  val io = new Bundle {
    val CK, E, TE = in Bool()
    val Q = out Bool()
  }
  mapClockDomain(clock = io.CK)
}

/** Buffer reset branches and externally loaded register outputs in ICS55. */
case class RccDriver() extends BlackBox {
  setBlackBoxName("BUFX8_9TSVT")
  noIoPrefix()
  val io = new Bundle { val A = in Bool(); val Y = out Bool() }
}

/** Always clocked by the reference clock. resetn is the cold reset input. */
case class AxiLite4Rcc(base: BigInt = RccMap.base, withPllControl: Boolean = true,
                       gateCount: Int = RccMap.count, withIwdg: Boolean = false,
                       withStrap: Boolean = false, withFabricDrain: Boolean = false) extends Component {
  require(!(withStrap && withPllControl))
  import RccMap.{count => _, _}
  private val count = gateCount
  require(count >= 8 && count <= 32)
  private val all = (BigInt(1) << count) - 1
  require(base >= 0 && base < (BigInt(1) << 32) && base % 4096 == 0)
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val externalReset, watchdogReset = in Bool()
    val iwdgReset = withIwdg generate (in Bool())
    val access, keepRunning, resetBlock = in Bits(count bits)
    val dmaActive = in Bool()
    val mmioBusy = withFabricDrain generate (in Bool())
    val resetPending = withFabricDrain generate (out Bool())
    val cpuIdle, wake, pllLock = in Bool()
    val pllMode = withStrap generate (in Bool())
    val systemResetn, sleepGrant, pllEnable = out Bool()
    val clocks, resetnOut, running = out Bits(count bits)
  }
  val refDomain = ClockDomain.current
  // Each asynchronous assertion lasts through at least two reference-clock edges.
  def released(raw: Bool): Bool = {
    val domain = refDomain.copy(reset = raw, config = refDomain.config.copy(resetActiveLevel = HIGH, resetKind = ASYNC))
    val sync = new ClockingArea(domain) {
      val first = RegNext(True) init False
      val second = RegNext(first) init False
      first.addTag(crossClockDomain)
    }
    sync.second
  }
  val coldOk = released(refDomain.isResetActive)
  val extOk = released(io.externalReset || refDomain.isResetActive)
  val wdOk = released(io.watchdogReset || refDomain.isResetActive)
  val independentOk = if (withIwdg) released(io.iwdgReset || refDomain.isResetActive) else True
  val alwaysOn = refDomain.copy(reset = coldOk)
  val softFire, clearCause = Bool()
  val retained = new ClockingArea(alwaysOn) {
    val cause = Reg(Bits(5 bits)) init 1
    val stretch = Reg(Bits(4 bits)) init 0
    stretch := (stretch |>> 1)
    when(softFire) { stretch := B"1111" }
    when(clearCause) { cause := 0 }
    when(!extOk) { cause(1) := True }
    when(!wdOk) { cause(2) := True }
    when(softFire) { cause(3) := True }
    when(!independentOk) { cause(4) := True }
  }
  val systemOk = released(!coldOk || !extOk || !wdOk || !independentOk || retained.stretch(0))
  def drive(value: Bool): Bool = {
    val driver = RccDriver()
    driver.io.A := value
    driver.io.Y
  }
  io.systemResetn := drive(systemOk)
  val gateDomain = refDomain.copy(reset = drive(systemOk))
  val control = new ClockingArea(refDomain.copy(reset = drive(systemOk))) {
    val a = io.axi
    val enable = gateDomain(Reg(Bits(count bits)) init all)
    val rejected = gateDomain(Reg(Bits(count bits)) init 0)
    val reset0, reset1 = Reg(Bits(count bits)) init 0
    val resetting = reset1
    val lockSync = BufferCC(io.pllLock, init = False)
    val pll = RegInit(False)
    val locked = pll && lockSync && (RegNext(pll && lockSync) init False)
    val lost = RegInit(False)
    val sleeping = RegInit(False)
    io.pllEnable := drive(pll)
    io.sleepGrant := sleeping && io.cpuIdle && !io.wake
    when(io.wake) { sleeping := False }

    // No second AW or W while a write response is pending. A reset command is
    // executed only after the response handshake and all older reads drain.
    val awFull, wFull, bValid, bError, rValid, rError, reboot = RegInit(False)
    // Payload contents are observable only with valid asserted. Keep the asynchronous
    // reset tree off these data flops; reset the associated valid bits instead.
    val awAddr = Reg(UInt(32 bits))
    val data = Reg(Bits(32 bits))
    val strb = Reg(Bits(4 bits))
    val rData = Reg(Bits(32 bits))
    // In the SoC, stop new addresses at the fabric boundary. The bridge
    // must still finish requests already accepted into the pipeline.
    if (withFabricDrain) io.resetPending := reboot
    val accept = if (withFabricDrain) systemOk else systemOk && !reboot
    a.aw.ready := accept && !awFull && !bValid
    a.w.ready := accept && !wFull && !bValid
    when(a.aw.fire) { awFull := True; awAddr := a.aw.addr }
    when(a.w.fire) { wFull := True; data := a.w.data; strb := a.w.strb }
    a.b.valid := drive(bValid)
    a.b.resp := drive(bError) ## False
    when(a.b.fire) { bValid := False }
    a.ar.ready := accept && !rValid
    a.r.valid := drive(rValid)
    // Equal VERSION bits can share a single flop. Give each bus lane its own driver.
    for (i <- 0 until 32) a.r.data(i) := drive(rData(i))
    a.r.resp := drive(rError) ## False
    when(a.r.fire) { rValid := False }
    def legal(addr: UInt) = addr(31 downto 12) === (base >> 12) && addr(11 downto 0) < 48 && addr(1 downto 0) === 0
    val cmd = awAddr(6 downto 2)
    val wide = awAddr(31 downto 12) === (base >> 12) && awAddr(11 downto 0) >= 0x40 &&
      awAddr(11 downto 0) <= 0x50 && awAddr(1 downto 0) === 0
    val commit = awFull && wFull
    val keyed = data === B(resetKey,32 bits) && strb.andR
    // Return SLVERR without side effects for a queued RCC write after the key.
    val valid = !reboot && (wide || (legal(awAddr) && (cmd =/= 6 || !strb.orR || (keyed && !io.dmaActive))))
    val lowWrite = commit && valid && strb(0)
    when(commit) {
      awFull := False; wFull := False; bValid := True; bError := !valid
      when(valid && cmd === 6 && keyed) { reboot := True }
    }
    val drained = if (withFabricDrain) !io.mmioBusy else True
    softFire := reboot && drained && !bValid && !rValid && !io.access.orR && !io.dmaActive
    clearCause := lowWrite && cmd === 5 && data(0)
    val bits = data(7 downto 0)
    when(lowWrite) {
      switch(cmd) {
        is(0) { enable(7 downto 0) := bits }
        is(1) { enable(7 downto 0) := enable(7 downto 0) | bits }
        is(2) { enable(7 downto 0) := enable(7 downto 0) & ~bits }
        is(4) { rejected(7 downto 0) := rejected(7 downto 0) & ~bits }
        is(7) {
          if (withPllControl) pll := data(0) else pll := False
          when(data(2)) { lost := False }
        }
        is(8) { sleeping := data(0) && !io.wake }
      }
    }
    when((RegNext(locked) init False) && pll && !lockSync) { lost := True }
    val blocked = io.access | io.resetBlock | resetting | B(count bits,default -> (io.dmaActive || io.access(Dma)))
    // The original low-byte bank never changes extension gates, even on SW.
    val lanes = Cat((0 until 4).map(i => B(8 bits,default -> strb(i)))).resize(count)
    val selected = data.resize(count) & lanes
    when(commit && wide && valid) {
      switch(cmd) {
        is(16) { enable := (enable & ~lanes) | selected }
        is(17) { enable := enable | selected }
        is(18) { enable := enable & ~selected }
        is(20) { rejected := rejected & ~selected }
      }
    }
    val pulse = Mux(commit && wide && valid && cmd === 19, selected,
      Mux(lowWrite && cmd === 3, bits.resize(count), B(0,count bits)))
    reset0 := pulse & ~blocked
    reset1 := reset0 | (pulse & ~blocked)
    when(pulse.orR) { rejected := rejected | (pulse & blocked) }
    io.resetnOut := B(count bits,default -> systemOk) & ~resetting
    // Register wake requests before opening the gate. The always-on adapter
    // withholds handshakes until the corresponding clock is actually available.
    val awake = gateDomain(RegNext(enable | io.access | resetting | B(count bits,default -> io.dmaActive)) init all)
    io.running := awake | io.keepRunning | resetting
    for (i <- 0 until count) {
      val gate = RccGate()
      gate.io.TE := False
      gate.io.E := io.running(i)
      io.clocks(i) := gate.io.Q
    }
    val readValue = Bits(32 bits)
    readValue := 0
    switch(a.ar.addr(6 downto 2)) {
      is(0) { readValue := enable(7 downto 0).resized }
      is(3) { readValue := resetting(7 downto 0).resized }
      is(4) { readValue := rejected(7 downto 0).resized }
      is(5) { readValue := retained.cause.resized }
      is(7) { readValue := (lost ## locked ## pll).resized }
      is(8) { readValue := (io.wake ## io.sleepGrant ## sleeping).resized }
      is(9) { readValue := io.running(7 downto 0).resized }
      is(10) { readValue := blocked(7 downto 0).resized }
      is(16) { readValue := enable.resized }
      is(19) { readValue := resetting.resized }
      is(20) { readValue := rejected.resized }
      is(21) { readValue := io.running.resized }
      is(22) { readValue := blocked.resized }
      is(23) { readValue := B(all,32 bits) }
      is(11) { readValue := B(0x52430100L,32 bits) }
      is(12) { readValue := B(refDomain.frequency.getValue.toLong,32 bits) }
      // Board strap, never a claim of analog lock. Clock selection is static through POR.
      if (withStrap) is(13) { readValue := (B(1,1 bits) ## io.pllMode).resized }
    }
    when(a.ar.fire) {
      val strapRead = if (withStrap) a.ar.addr === base + 0x34 else False
      val readable = legal(a.ar.addr) || strapRead || a.ar.addr === base + 0x30 ||
        (a.ar.addr >= base+0x40 && a.ar.addr <= base+0x5c && a.ar.addr(1 downto 0) === 0)
      rValid := True; rError := !readable
      rData := Mux(readable, readValue, B(0,32 bits))
    }
  }
}

object RccGen extends App {
  Sys.spinalConfig.generateVerilog(AxiLite4Rcc())
}
