package CPU_TEST.peripheral.Gtim

import CPU_TEST.peripheral.Common.{Dio, TimerCascade}
import spinal.core._
import spinal.lib._

/** 单时钟域。外部输入只生成时钟使能，不直接驱动时钟树。 */
case class GtimDriver(dio: Dio, etr: Bool, itr: Bits, control: GtimControl, cfg: GtimConfig,
                      cascade: Option[TimerCascade] = None) extends Area {
  import control._

  private val cen = cr1(0)
  private val dir = cr1(4)
  private val cms = cr1(6 downto 5).asUInt
  private val sms = if (cfg.withSlaveModes) smcr(2 downto 0).asUInt else U(0, 3 bits)
  private val encoder = if (cfg.withSlaveModes && cfg.withEncoder) sms >= 1 && sms <= 3 else False
  private val cnt = Reg(UInt(32 bits)) init 0
  private val pscCount = Reg(UInt(16 bits)) init 0
  private val repCount = Reg(UInt(8 bits)) init 0

  // ICxF/ETF：采样周期最大 128 拍，连续 1..8 个样本一致才接受新电平。
  private val dts = cr1(9 downto 8).mux(
    B"01" -> U(2, 3 bits), B"10" -> U(4, 3 bits), default -> U(1, 3 bits))
  private def filter(input: Bool, code: UInt): Bool = if (!cfg.withInputFilter) input else {
    val period = UInt(8 bits)
    val last = UInt(3 bits)
    period := Mux(code === 0, dts.resize(8), U(1, 8 bits))
    last := 0
    switch(code) {
      is(1) { last := 1 }
      is(2) { last := 3 }
      is(3) { last := 7 }
      val table = Seq((2, 6), (2, 8), (4, 6), (4, 8), (8, 6), (8, 8),
                      (16, 5), (16, 6), (16, 8), (32, 5), (32, 6), (32, 8))
      for (((div, samples), index) <- table.zipWithIndex) {
        is(index + 4) { period := (dts << log2Up(div)).resized; last := samples - 1 }
      }
    }
    val phase = Reg(UInt(7 bits)) init 0
    val stable = Reg(UInt(3 bits)) init 0
    val level = RegInit(False)
    when(phase >= (period - 1).resize(7)) {
      phase := 0
      when(input === level || stable >= last) {
        stable := 0
        level := input
      } otherwise { stable := stable + 1 }
    } otherwise { phase := phase + 1 }
    Mux(code === 0 && dts === 1, input, level)
  }

  private val pin = BufferCC(dio.i, init = B(0, 4 bits))
  private val ti = cloneOf(pin)
  ti := pin
  when(cr2(7)) { ti(0) := pin(2 downto 0).xorR }
  private val filtered = Bits(4 bits)
  for (i <- 0 until 4) {
    val source = Mux(select(i) === 2, ti(i ^ 1), ti(i))
    filtered(i) := filter(source, channel(i)(7 downto 4).asUInt)
  }
  private val edge = filtered ^ (RegNext(filtered) init 0)
  private def terminal(code: Bits): UInt = ((U(1, 4 bits) |<< code.asUInt) - 1).resize(3)

  // ETR 极性、1/2/4/8 分频后再滤波，分频后的脉冲保留原输入高电平宽度。
  private val ext = BufferCC(etr, init = False) ^ smcr(15)
  private val extCount = Reg(UInt(3 bits)) init 0
  private val pass = RegInit(False)
  private val extLast = terminal(smcr(13 downto 12))
  when(!ext) { pass := False }
  when(ext.rise(False)) {
    pass := extCount >= extLast
    extCount := Mux(extCount >= extLast, U(0), extCount + 1)
  }
  private val prescaled = Mux(smcr(13 downto 12) === 0, ext, pass)
  private val etrf = filter(prescaled, smcr(11 downto 8).asUInt)
  private val etrPulse = etrf.rise(False)

  private val trigger = Bool()
  trigger := False
  if (cfg.withSlaveModes) {
    switch(smcr(6 downto 4).asUInt) {
      for (i <- 0 until 4) is(i) { trigger := itr(i) }
      is(4) { trigger := edge(0) }
      is(5) { trigger := filtered(0) ^ ccer(1) }
      is(6) { trigger := filtered(1) ^ ccer(5) }
      is(7) { trigger := etrf }
    }
  }
  private val rawEdge = Bool()
  rawEdge := trigger.rise(False)
  if (cfg.withSlaveModes) {
    switch(smcr(6 downto 4).asUInt) {
      cascade.foreach { link =>
        is(0) { when(link.itr0IsPulse) { rawEdge := itr(0) } }
        is(1) { when(link.itr1IsPulse) { rawEdge := itr(1) } }
      }
      is(4) { rawEdge := edge(0) }
      is(5) { when(ccer(1) && ccer(3)) { rawEdge := edge(0) } }
      is(6) { when(ccer(5) && ccer(7)) { rawEdge := edge(1) } }
      is(7) { rawEdge := etrPulse }
    }
  }
  // MSM 延迟本地动作，允许下级通过 TRGO 与本级同沿启动。
  private val triggerRise = Mux(smcr(7), RegNext(rawEdge) init False, rawEdge)
  private val gateLevel = Mux(smcr(7), RegNext(trigger) init False, trigger)
  private val gate = sms =/= 5 || gateLevel
  private val slaveReset = triggerRise && sms === 4
  private val start = triggerRise && sms === 6
  private val triggerEvent = Mux(sms === 5, gateLevel ^ (RegNext(gateLevel) init False), triggerRise && sms =/= 0)

  private val a = filtered(0) ^ ccer(1)
  private val b = filtered(1) ^ ccer(5)
  private val aEdge = a ^ (RegNext(a) init False)
  private val bEdge = b ^ (RegNext(b) init False)
  private val encValid = aEdge ^ bEdge
  private val encStep = encValid && Mux(sms === 1, bEdge, Mux(sms === 2, aEdge, True))
  private val encDown = aEdge ^ a ^ b
  private val down = Mux(encoder, encDown, dir)
  private val sourceTick = Mux(encoder, encStep, Mux(smcr(14), etrPulse, sms =/= 7 || triggerRise))
  private val advance = cen && gate && arrActive =/= 0 && sourceTick
  // Writing CNT replaces the counter step, without changing prescaler phase.
  private val writeCount = Bool()
  private val divided = advance && pscCount === pscActive
  private val tick = divided && !writeCount
  when(advance) { pscCount := Mux(divided, U(0), pscCount + 1) }

  // 中心对齐只经过每个端点一次，DIR 在到达端点的同一拍翻转。
  private val center = cms =/= 0 && !encoder
  private val nextCnt = UInt(32 bits)
  private val overflow = Bool()
  nextCnt := cnt
  overflow := False
  when(tick) {
    when(down) {
      nextCnt := cnt - 1
      when(Mux(center, cnt <= 1, cnt === 0)) {
        overflow := True
        nextCnt := Mux(center, U(0), arrActive)
      }
    } otherwise {
      nextCnt := cnt + 1
      when(Mux(center, cnt >= arrActive - 1, cnt >= arrActive)) {
        overflow := True
        nextCnt := Mux(center, arrActive, U(0))
      }
    }
    cnt := nextCnt
  }
  private val reinit = egr(0) || slaveReset
  private val terminalUpdate = overflow && repCount === 0
  private val update = !cr1(1) && (terminalUpdate || reinit)
  // Buffer RCR until the next repetition boundary or software/slave restart.
  when(terminalUpdate || reinit) { repCount := rcr }
    .elsewhen(overflow) { repCount := repCount - 1 }
  when(reinit) {
    cnt := Mux(!center && !encoder && dir, Mux(cr1(7) && !cr1(1), arr, arrActive), U(0))
    pscCount := 0
  }

  private val ccEvents = Bits(4 bits)
  private val captures = Bits(4 bits)
  private val captureData = Vec(UInt(32 bits), 4)
  private val ocRef = Bits(4 bits)
  // Use the resolved next state including software writes, preload and direction changes.
  private val compareCnt = if (cfg.registerPwmCompare) cnt.getAheadValue() else cnt
  private val compareDir = if (cfg.registerPwmCompare) cr1.getAheadValue()(4) else dir
  private val directionMatch = !center || cms === 3 || (cms === 1 && dir) || (cms === 2 && !dir)
  for (i <- 0 until 4) {
    val ch = channel(i)
    val mode = ch(6 downto 4).asUInt
    val input = select(i) =/= 0
    val enable = ccer(4 * i)
    val polarity = ccer(4 * i + 1)
    val both = ccer(4 * i + 3)
    val captureEdge = Mux(select(i) === 3, triggerRise, edge(i) && (both || (filtered(i) ^ polarity)))
    val icCount = Reg(UInt(3 bits)) init 0
    val icLast = terminal(ch(3 downto 2))
    val capture = input && enable && captureEdge && icCount >= icLast
    when(!input || !enable || capture) { icCount := 0 }
      .elsewhen(captureEdge) { icCount := icCount + 1 }
    captures(i) := input && (capture || egr(i + 1))
    // 硬件捕获取本拍 tick 后、从模式复位前的值；软件 CCxG 取当前 CNT。
    captureData(i) := Mux(capture, nextCnt, cnt)
    val compare = !input && tick && (nextCnt === ccrActive(i) || (overflow && ccrActive(i) > arrActive))
    ccEvents(i) := egr(i + 1) || capture || (compare && directionMatch)

    val latch = RegNext(ocRef(i)) init False
    when(compare || (!input && egr(i + 1))) {
      switch(mode) {
        is(1) { latch := True }
        is(2) { latch := False }
        is(3) { latch := !latch }
      }
    }
    // Quadrature polarity is meaningful only on a transition. Hold DIR in between.
    val threshold = if (cfg.registerPwmCompare) ccrActive(i).getAheadValue() else ccrActive(i)
    val comparePwm = Mux(compareDir, compareCnt <= threshold, compareCnt < threshold)
    // CNT, CCR and DIR all reset to zero, so the corresponding PWM comparison is false.
    val pwm = if (cfg.registerPwmCompare) RegNext(comparePwm) init False else comparePwm
    ocRef(i) := latch
    switch(mode) {
      is(4) { ocRef(i) := False }
      is(5) { ocRef(i) := True }
      is(6) { ocRef(i) := pwm }
      is(7) { ocRef(i) := !pwm }
    }
    if (cfg.withSlaveModes) {
      // Only the accepted start can force the first PWM sample. Never extend
      // a zero-duty pulse until overflow or react to a trigger while running.
      val fast = RegNext(start && !cen && !input && ch(2) && !(cr1(3) && update)) init False
      when(fast && mode >= 6) { ocRef(i) := mode === 6 }
    }
    val clear = RegInit(False)
    when(update) { clear := False }
    when(ch(7) && etrf) { clear := True }
    when(clear && ch(7) && mode =/= 4 && mode =/= 5) { ocRef(i) := False }
    dio.oen(i) := !input && enable
    dio.o(i) := dio.oen(i) && (ocRef(i) ^ polarity)
  }

  cascade.foreach(_.trgoIsPulse := TimerCascade.isPulse(cr2))
  private val trgo = Bool()
  trgo := False
  switch(cr2(6 downto 4).asUInt) {
    is(0) { trgo := egr(0) || (RegNext(slaveReset) init False) }
    is(1) { trgo := (cen && gate) || (smcr(7) && start) }
    is(2) { trgo := update }
    is(3) { trgo := ccEvents(0) }
    for (i <- 0 until 4) is(i + 4) { trgo := ocRef(i) }
  }

  def dr_cnt(data: Bits, write: Bool): Bits = {
    writeCount := write
    when(write) { cnt := data.asUInt }
    cnt.asBits
  }
  def dr_start(): Bool = start
  def dr_dir_auto(): Bool = center || encoder
  def dr_dir_change(): Bool = (center && (overflow || reinit)) || (encoder && tick)
  def dr_direction(): Bool = Mux(encoder, encDown, !reinit && !dir)
  def dr_update(): Bool = update
  def dr_update_request(): Bool = update && (terminalUpdate || !cr1(2))
  def dr_trigger(): Bool = triggerEvent || egr(6)
  def dr_trgo(): Bool = trgo
  def dr_cc_events(): Bits = ccEvents
  def dr_captures(): Bits = captures
  def dr_capture_data(index: Int): UInt = captureData(index)
}
