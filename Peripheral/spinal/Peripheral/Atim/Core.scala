package CPU_TEST.peripheral.Atim

import CPU_TEST.peripheral.Common.TimerCascade
import spinal.core._
import spinal.lib._

class PreloadRegister(config: UInt, nextConfig: UInt, buffered: Bool, update: Bool, resetValue: BigInt = 0) extends Area {
  val active = Reg(UInt(config.getWidth bits)) init resetValue
  val next = Mux(!buffered, nextConfig, Mux(update, config, active))
  active := next
}

class AtimCore(t: AxiLite4Atim) extends Area {
  import t.io._
  import t.bus._
  val locked = RegInit(False)
  val bdtr = Reg(Bits(16 bits)) init 0
  val lock = bdtr(9 downto 8).asUInt
  when(writing(17) && strb(1)) { locked := True }
  def protect(old: Bits, fresh: Bits, keep: Bits) = (old & keep) | (fresh & ~keep)
  def bitsIf(cond: Bool, value: Int) = Mux(cond, B(value, 16 bits), B(0, 16 bits))
  class Config(i: Int, maskBits: Int, keep: Bits = B(0,16 bits)) extends Area {
    val value = Reg(Bits(16 bits)) init 0
    val next = protect(value, merge(i, value), keep) & B(maskBits,16 bits)
    value := next
    words(i) := value.resized
  }
  val r1 = new Config(0,0x3ff); val cr1 = r1.value; val nextCr1 = r1.next
  val r2 = new Config(1,0x7ffd,bitsIf(lock >= 1,0x7f00)); val cr2 = r2.value; val nextCr2 = r2.next
  val slaveMode = new Config(2,0xfff7); val smcr = slaveMode.value; val nextSmcr = slaveMode.next
  val dier = new Config(3,0x7fff).value
  val sr = Reg(Bits(16 bits)) init 0
  words(4) := sr.resized
  val egr = merge(5,B(0,8 bits)); words(5) := 0
  val modes = Array.tabulate(2)(i => new Config(6+i,0xffff,bitsIf(lock === 3,0x7878)))
  val enables = new Config(8,0xbfff,bitsIf(lock >= 2,0xaaaa))
  val cm = Array.tabulate(4)(i => modes(i/2).value.subdivideIn(8 bits)(i%2))
  val nextCm = Array.tabulate(4)(i => modes(i/2).next.subdivideIn(8 bits)(i%2))
  val ccer = enables.value.subdivideIn(4 bits)
  val nextCcer = enables.next.subdivideIn(4 bits)
  val cnt = Reg(UInt(32 bits)) init 0
  words(9) := cnt.asBits
  val psc = new Config(10,0xffff).value.asUInt
  val arr = Reg(UInt(32 bits)) init U(0xffffffffL,32 bits)
  val nextArr = merge(11,arr.asBits).asUInt
  arr := nextArr; words(11) := arr.asBits
  val rcr = new Config(12,0xff).value(7 downto 0).asUInt
  words(17) := bdtr.resized
  val dmaControl = new Config(18,0x1f1f)
  words(19) := 0
  val dead = new Config(20,0xffff,bitsIf(lock >= 1,0xffff)).value.asUInt

  val inputs = new Inputs(t,this)
  import inputs.{sms,encoder,encStep,encDown,trig,gate,etEdge,etLevel}
  val resetTrigger = sms === 4 && trig
  val reinit = resetTrigger || egr(0)
  val com = egr(5) || (cr2(2) && trig)
  val update = Bool()
  val period = new PreloadRegister(arr,nextArr,nextCr1(7),update,0xffffffffL)
  val top = period.active
  val cms = cr1(6 downto 5).asUInt
  val center = cms =/= 0 && !encoder
  val down = Mux(encoder,encDown,cr1(4))
  val source = Mux(encoder,encStep,Mux(smcr(14),etEdge,Mux(sms === 7,trig,True)))
  val running = cr1(0) && (sms =/= 5 || gate) && top =/= 0
  val pulse = running && source
  val pscActive, pscCount = Reg(UInt(16 bits)) init 0
  val reload = Mux(update,psc,pscActive)
  when(update) { pscActive := psc }
  when(reinit || (pulse && pscCount === 0)) { pscCount := reload }
    .elsewhen(pulse) { pscCount := pscCount - 1 }
  val writeCnt = writing(9) && strb.orR
  val step = pulse && pscCount === 0 && !writeCnt
  val hit = Mux(down,cnt <= center.asUInt.resize(32),cnt >= Mux(center,top-1,top))
  val boundary = step && hit
  val repeat = Reg(UInt(8 bits)) init 0
  val natural = boundary && repeat === 0
  when(reinit || natural) { repeat := rcr } elsewhen(boundary) { repeat := repeat - 1 }
  update := !cr1(1) && (natural || reinit)
  val updateReq = update && (natural || !cr1(2))
  val delta = Mux(down,U(0xffffffffL,32 bits),U(1,32 bits))
  val limit = Mux(down ^ center,top,U(0,32 bits))
  val counted = Mux(step,Mux(hit,limit,cnt+delta),cnt)
  val restartValue = Mux(!center && !encoder && down,period.next,U(0,32 bits))
  val finalCnt = Mux(writeCnt,merge(9,cnt.asBits).asUInt,Mux(reinit,restartValue,counted))
  cnt := finalCnt
  val finalDir = Mux(encoder,Mux(step,encDown,cr1(4)),Mux(center,!reinit && (cr1(4) ^ boundary),nextCr1(4)))
  cr1(4) := finalDir
  val stop = cr1(3) && update
  val start = sms === 6 && trig && !cr1(0) && !stop
  when(stop) { cr1(0) := False } elsewhen(start) { cr1(0) := True }

  val nextBdtr = protect(bdtr,merge(17,bdtr),bitsIf(locked,0x300) | bitsIf(lock >= 1,0x7000) | bitsIf(lock >= 2,0xc00)) & B(0xff00,16 bits)
  // Decode before registering. Simultaneous BKE/BKP changes must not glitch the async set.
  val highTrip = RegNext(nextBdtr(12) && nextBdtr(13)) init False
  val lowTrip = RegNext(nextBdtr(12) && !nextBdtr(13)) init False
  val fault = (highTrip && bkin) || (lowTrip && !bkin)
  // Async assertion catches pulses while clk is stopped. Release only after two clean edges.
  val releaseDomain = ClockDomain.current.copy(reset = fault || ClockDomain.current.isResetActive, config = ClockDomain.current.config.copy(resetActiveLevel = HIGH, resetKind = ASYNC))
  val brk = new ClockingArea(releaseDomain) {
    val first = RegInit(True)
    val hold = RegInit(True)
    first := False; hold := first
  }
  // Initial release also blocks enabling. Do not report reset itself as a break event.
  val inhibit = fault || brk.hold
  val breaking = inhibit || egr(7)
  val breakEvent = fault || (brk.hold && inputs.filled) || egr(7)
  val moeWrite = writing(17) && strb(1)
  val permit = !breaking && (nextBdtr(15) || (!moeWrite && bdtr(14) && update))
  bdtr := permit ## nextBdtr(14 downto 0)

  val events = Bits(8 bits)
  val over, readClear = Bits(4 bits)
  val refs = Bits(4 bits)
  val channels = Array.tabulate(4) { i => new Area {
    val input = cm(i)(1 downto 0) =/= 0
    val outputNext = nextCm(i)(1 downto 0) === 0
    val config = Reg(UInt(32 bits)) init 0
    val captured = Reg(UInt(32 bits)) init 0
    val cfgNext = Mux(input,config,merge(13+i,config.asBits).asUInt)
    config := cfgNext
    words(13+i) := Mux(input,captured,config).asBits
    val compare = new PreloadRegister(config,cfgNext,outputNext && nextCm(i)(3),update)
    val sw = egr(i+1)
    val capture = input && (inputs.capture(i) || sw)
    when(capture) { captured := Mux(inputs.capture(i),counted,cnt) }
    readClear(i) := reading(13+i) && input
    over(i) := capture && sr(i+1) && !readClear(i)
    val matched = step && counted === compare.active
    val flagDir = !center || Mux(down,cms(0),cms(1))
    events(i+1) := sw || Mux(input,capture,matched && flagDir)

    // Only OCxM, E and NE are commutated. Configuration reads always return preload data.
    def ctrl(m: Bits, e: Bits) = m(6 downto 4) ## e(2) ## e(0)
    val saved = Reg(Bits(5 bits)) init 0
    val pending = ctrl(cm(i),ccer(i))
    val direct = ctrl(nextCm(i),nextCcer(i))
    val control = if(i == 3) direct else Mux(!outputNext,B(0,5 bits),Mux(nextCr2(0),Mux(com && !input,pending,saved),direct))
    saved := control
    val mode = control(4 downto 2).asUInt
    val ref = RegInit(False)
    val pwm = Mux(finalDir,finalCnt <= compare.next,finalCnt < compare.next)
    // OCxFE only overrides PWM on a trigger that actually starts the counter.
    val fast = nextCm(i)(2) && start
    val change = matched || sw
    val cleared = RegInit(False)
    val clear = nextCm(i)(7) && (etLevel || (cleared && !update))
    cleared := outputNext && clear
    val value = Vec(ref,ref || change,ref && !change,ref ^ change,False,True,pwm || fast,!(pwm || fast))(mode)
    val requested = outputNext && !clear && value
    ref := requested; refs(i) := ref
    val main = outputNext && control(0)
    val comp = outputNext && control(1)
    val pair = RegNext(main || comp) init False
    val mainEnable = RegNext(main) init False
    val compEnable = RegNext(comp) init False
    val drive = bdtr(15) && !inhibit
    def pin(enabled: Bool, on: Bool, polarity: Bool, idle: Bool, oe: Bool, o: Bool): Unit = {
      oe := pair && Mux(drive,enabled || bdtr(11),bdtr(10))
      o := oe && Mux(drive,(enabled && on) ^ polarity,idle)
    }
    val mainOn = if(i == 3) ref else {
      val dt = DeadTime()
      dt.io.reference := requested
      dt.io.allow := permit && Mux(requested,main,comp)
      dt.io.ticks := dead
      pin(compEnable,dt.io.compOn,ccer(i)(3),cr2(9+2*i),chNOe(i),chN(i))
      dt.io.mainOn
    }
    pin(mainEnable,mainOn,ccer(i)(1),cr2(8+2*i),ch.oen(i),ch.o(i))
  }}
  events(0) := updateReq; events(5) := com; events(6) := trig || egr(6); events(7) := breakEvent
  val clearMask = (Mux(writing(4),mask & ~data,B(0,32 bits)).resize(16) | (readClear ## False).resize(16))
  sr := (sr & ~clearMask) | (over ## False ## events).resize(16)
  val irq = dier & sr
  irqUpdate := irq(0); irqCC := irq(4 downto 1).orR; irqTriggerCom := irq(6 downto 5).orR; irqBreak := irq(7)
  dmaUpdate := RegNext(dier(8) && updateReq) init False
  dmaCom := RegNext(dier(13) && com) init False
  dmaTrigger := RegNext(dier(14) && events(6)) init False
  dmaCapture := RegNext(dier(12 downto 9) & Mux(cr2(3),B(4 bits, default -> update),events(4 downto 1))) init 0
  val master = Vec(Seq(egr(0),cr1(0),update,events(1)) ++ refs.asBools)(cr2(6 downto 4).asUInt)
  def masterTiming(signal: Bool): Bool = Mux(smcr(7),RegNext(signal) init False,signal)
  trgo := masterTiming(master)
  if (t.withCascade) cascade.trgoIsPulse := masterTiming(TimerCascade.isPulse(cr2))
}
