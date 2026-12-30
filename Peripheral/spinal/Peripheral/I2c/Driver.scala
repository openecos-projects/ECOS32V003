package CPU_TEST.peripheral.I2c

import spinal.core._
import spinal.lib._

case class I2cDriverConfig(clkDivWidth: Int = 16, minClkDiv: Int = 4, timeoutLog2: Int = 12) {
  require(clkDivWidth >= 3 && clkDivWidth <= 16)
  require(minClkDiv >= 2 && minClkDiv < (1 << clkDivWidth))
  require(timeoutLog2 >= 4 && timeoutLog2 <= 24)
}

/** 开漏线，Low = 1 只拉低，0 释放；In 是含外部上拉和其他器件的实际线电平。 */
case class I2cDriverIo() extends Bundle {
  val sclIn, sdaIn, sclLow, sdaLow = Bool()
}

/** 只报告本拍发生的事件；软件可见的粘滞位及清除规则全部在 Core。 */
case class I2cEvents() extends Bundle {
  val done, ackError, timeout, arbitration, stuck = Bool()
  val addrHit, stop, underrun, nack, txTaken = Bool()
  val rxValid = Bool()
  val rxData = Bits(8 bits)
}

trait I2cDriverApi {
  def dr_cfg(enable: Bool, slave: Bool, loop: Bool, divider: UInt, own: Bits, stretch: Bool): Unit
  def dr_slave_data(data: Bits, valid: Bool, unread: Bool): Unit
  def dr_start(): Unit
  def dr_write_byte(data: Bits): Unit
  def dr_read_byte(nack: Bool): Unit
  def dr_stop(): Unit
  def dr_busy(): Bool
  def dr_slave_busy(): Bool
  def dr_stretching(): Bool
  def dr_scl(): Bool
  def dr_sda(): Bool
  def dr_events(): I2cEvents
}

/** 主机、7/10 位从机。两个引擎互斥，仅使用系统时钟，不把外部 SCL 当作时钟。 */
case class I2cDriver(io: I2cDriverIo, cfg: I2cDriverConfig = I2cDriverConfig())
    extends Area with I2cDriverApi {
  private val masterEn, slaveEn, loopback, stretchEn = Bool()
  private val div = UInt(cfg.clkDivWidth bits)
  private val address = Bits(7 bits)
  private val rxPending, txValid = Bool()
  private val txData = Bits(8 bits)

  override def dr_cfg(enable: Bool, slave: Bool, loop: Bool, divider: UInt, own: Bits, stretch: Bool): Unit = {
    masterEn := enable && !slave
    slaveEn := enable && slave
    loopback := loop
    div := Mux(divider < cfg.minClkDiv, U(cfg.minClkDiv, cfg.clkDivWidth bits), divider)
    address := own
    stretchEn := stretch
  }

  override def dr_slave_data(data: Bits, valid: Bool, unread: Bool): Unit = {
    txData := data
    txValid := valid
    rxPending := unread
  }

  val filter, tenBit, pecClear, pecEnable, balanced = Bool()
  val pec = Reg(Bits(8 bits)) init 0
  val fullAddress = Bits(10 bits)
  private def filtered(pin: Bool): Bool = {
    val sync = BufferCC(pin, init = True)
    val prev = RegNext(sync) init True
    val older = RegNext(prev) init True
    val value = RegInit(True)
    when(sync === prev && sync === older) { value := sync }
    Mux(filter,value,sync)
  }
  private val scl = filtered(io.sclIn)
  private val sda = filtered(io.sdaIn)
  private val event = I2cEvents()
  event.assignFromBits(B(0, event.getBitsWidth bits))

  private object Phase extends SpinalEnum {
    val idle, startSetup, startHigh, startHold, setup, high, low, holdLow, stopSetup, stopHigh, stopHold, clearLow, clearHigh, clearEnd = newElement()
  }

  private val mst = new Area {
    val phase = Reg(Phase()) init Phase.idle
    val sclLow, sdaLow = RegInit(False)
    val shift = Reg(Bits(8 bits)) init 0
    val read, nack = RegInit(False)
    val index = Reg(UInt(4 bits)) init 0
    val ackBit = index === 8
    val busy = phase =/= Phase.idle
    val timer = Reg(UInt((cfg.clkDivWidth+1) bits)) init 0
    val waitCnt = Reg(UInt(cfg.timeoutLog2 bits)) init 0
    val waitHigh = phase === Phase.high || phase === Phase.startHigh || phase === Phase.stopHigh || phase === Phase.clearHigh
    val waiting = waitHigh && (!scl || (phase === Phase.startHigh && !sda))
    // Standard mode needs >= 4 us high. Extend high and framing phases
    // to two ticks while keeping data setup + low at two ticks in total.
    val extended = balanced && phase =/= Phase.low && phase =/= Phase.setup && phase =/= Phase.holdLow
    val limit = Mux(extended,(div ## True).asUInt,div.resize(cfg.clkDivWidth+1))
    val tick = timer >= limit

    // 无拉伸时一位为 low / setup / high 三个节拍。前两拍允许 SCL 通过同步器，
    // 更久的外部拉伸结束后重新计完整高电平，不能在刚释放 SCL 时就采样。
    // Allow two synchronizer cycles plus three samples when filtering.
    val settling = Mux(filter,U(5,3 bits),U(2,3 bits))
    when(!masterEn || !busy || tick || (waiting && waitCnt >= settling)) {
      timer := 0
    } otherwise { timer := timer + 1 }
    when(masterEn && waiting) { waitCnt := waitCnt + 1 } otherwise { waitCnt := 0 }

    // Master SMBus PEC accumulator, excluding ACK/NACK and START/STOP.
    when(pecClear) { pec := 0 }
      .elsewhen(pecEnable && masterEn && phase === Phase.high && tick && !waiting && !ackBit) {
        pec := (pec |<< 1) ^ Mux(pec.msb ^ sda,B(7,8 bits),B(0,8 bits))
      }
    def finish(): Unit = {
      phase := Phase.idle
      event.done := True
    }

    when(!masterEn || (waiting && waitCnt.andR)) {
      phase := Phase.idle
      sclLow := False
      sdaLow := False
      event.timeout := masterEn
      event.done := masterEn
    } elsewhen(masterEn && !loopback && phase === Phase.high && scl && !sda && !sdaLow &&
      ((!read && !ackBit) || (read && ackBit)) && tick) {
      // A released one was overridden. Immediately yield without generating STOP.
      sclLow := False; sdaLow := False; event.arbitration := True; finish()
    } elsewhen(tick && !waiting) {
      switch(phase) {
        is(Phase.startSetup) { sclLow := False; phase := Phase.startHigh }
        is(Phase.startHigh)  { sdaLow := True;  phase := Phase.startHold }
        is(Phase.startHold)  { sclLow := True; index := 0; phase := Phase.holdLow }
        is(Phase.setup)      { sclLow := False; phase := Phase.high }
        is(Phase.high) {
          sclLow := True
          when(ackBit) {
            nack := !loopback && sda
            phase := Phase.holdLow
          } otherwise {
            phase := Phase.low
            shift := shift(6 downto 0) ## (sda && !loopback)
            index := index + 1
          }
        }
        is(Phase.low) {
          // 第九位：TX 释放 SDA 采样从机，RX 按请求发送 ACK 或 NACK。
          sdaLow := Mux(ackBit, read && !nack, !read && !shift.msb)
          phase := Phase.setup
        }
        is(Phase.holdLow) {
          // START 或第九位下降沿后先保持一个低节拍；即使下一条 CMD 已在等待，
          // 配合下一次 setup 也能保证 SCL 低电平不少于两个节拍。
          when(ackBit) {
            event.ackError := !read && nack
            event.rxValid := read
            event.rxData := shift
          }
          finish()
        }
        is(Phase.clearLow) { sclLow := False; phase := Phase.clearHigh }
        is(Phase.clearHigh) {
          sclLow := True
          when(sda || index === 8) { phase := Phase.clearEnd }
            .otherwise { index := index+1; phase := Phase.clearLow }
        }
        is(Phase.clearEnd) { sdaLow := True; phase := Phase.stopSetup }
        is(Phase.stopSetup) { sclLow := False; phase := Phase.stopHigh }
        is(Phase.stopHigh)  { sdaLow := False; phase := Phase.stopHold }
        is(Phase.stopHold)  { event.stuck := !sda; finish() }
      }
    }
  }

  def recover(): Unit = when(masterEn && !mst.busy) {
    mst.index := 0; mst.sdaLow := False; mst.sclLow := True; mst.phase := Phase.clearLow
  }
  override def dr_start(): Unit = when(masterEn && !mst.busy) {
    // 初次 START 不额外拉低 SCL；repeated START 先在低电平释放 SDA。
    mst.sdaLow := False
    mst.phase := Phase.startSetup
  }
  private def transfer(data: Bits, read: Bool, nack: Bool): Unit = when(masterEn && !mst.busy) {
    mst.sclLow := True
    mst.sdaLow := !read && !data.msb
    mst.read := read
    mst.nack := nack
    mst.index := 0
    mst.shift := data
    mst.phase := Phase.setup
  }
  override def dr_write_byte(data: Bits): Unit = transfer(data, False, False)
  override def dr_read_byte(nack: Bool): Unit = transfer(B(0, 8 bits), True, nack)
  override def dr_stop(): Unit = when(masterEn && !mst.busy) {
    mst.sclLow := True
    mst.sdaLow := True
    mst.phase := Phase.stopSetup
  }

  private object SlavePhase extends SpinalEnum {
    val idle, addr, secondAddr, receive, send, ignore = newElement()
  }
  private val slv = new Area {
    import SlavePhase._
    val prevScl = RegNext(scl) init True
    val prevSda = RegNext(sda) init True
    val rise = scl && !prevScl
    val fall = !scl && prevScl
    val start = scl && prevScl && prevSda && !sda
    val stop = scl && prevScl && !prevSda && sda
    val phase = Reg(SlavePhase()) init idle
    val index = Reg(UInt(4 bits)) init 0
    val shift = Reg(Bits(8 bits)) init 0
    val sdaLow, waitTx, waitRx = RegInit(False)
    val active = phase =/= idle
    val addressed = RegInit(False)
    val prefixMatch = shift(7 downto 1) === (B"11110" ## fullAddress(9 downto 8))
    // TX 拉伸结束时，先把首位送到 SDA，下一拍才能释放 SCL。
    val txSetup = RegNext(waitTx) init False
    val stretch = waitTx || waitRx || txSetup

    def loadTx(): Unit = {
      shift := Mux(txValid, txData, B(0xff, 8 bits))
      sdaLow := txValid && !txData.msb
      event.txTaken := txValid
      event.underrun := !txValid
    }

    val stretchTimer = Reg(UInt(cfg.timeoutLog2 bits)) init 0
    when(slaveEn && stretch) { stretchTimer := stretchTimer+1 } otherwise { stretchTimer := 0 }
    when(!slaveEn || stop || stretchTimer.andR) { addressed := False }
    when(!slaveEn || start || stop || stretchTimer.andR) {
      when(slaveEn && stretchTimer.andR) { event.timeout := True; txSetup := False }
      event.stop := slaveEn && active && stop
      phase := Mux(slaveEn && start, addr, idle)
      index := 0
      sdaLow := False
      waitTx := False
      waitRx := False
    } elsewhen(waitTx) {
      // 禁止拉伸时仍无数据则发 0xff，并上报欠载。
      when(txValid || !stretchEn) { loadTx(); waitTx := False }
    } elsewhen(waitRx) {
      when(!rxPending || !stretchEn) { waitRx := False }
    } elsewhen(active && phase =/= ignore) {
      when(rise) {
        when(index =/= 8) {
          when(phase =/= send) { shift := shift(6 downto 0) ## sda }
          index := index + 1
        } otherwise {
          index := 0
          switch(phase) {
            is(addr) {
              // 使用第八位下降沿实际送出的 ACK，不重新比较可能已改写的地址。
              event.addrHit := sdaLow && (!tenBit || shift(0))
              phase := Mux(sdaLow, Mux(shift(0), send, Mux(tenBit,secondAddr,receive)), ignore)
              when(!sdaLow || !shift(0)) { addressed := False }
            }
            is(secondAddr) {
              addressed := sdaLow; event.addrHit := sdaLow
              phase := Mux(sdaLow,receive,ignore)
            }
            is(receive) { event.rxValid := True; event.rxData := shift }
            is(send) {
              when(sda) { event.nack := True; phase := ignore }
            }
          }
        }
      }
      when(fall) {
        when(index === 8) {
          // 复位地址 0 不应答 general call。
          val matchAddr = Mux(tenBit,prefixMatch && (!shift(0) || addressed),address.orR && shift(7 downto 1) === address)
          sdaLow := phase === receive || (phase === addr && matchAddr) || (phase === secondAddr && shift === fullAddress(7 downto 0))
        } elsewhen(index === 0) {
          sdaLow := False
          // 只在 ACK 结束后的下降沿接管低电平，不能截短 ACK 高电平。
          when(phase === send) {
            when(stretchEn && !txValid) { waitTx := True } otherwise { loadTx() }
          } elsewhen(phase === receive && stretchEn && rxPending) {
            waitRx := True
          }
        } elsewhen(phase === send) {
          sdaLow := !shift(6)
          shift := shift(6 downto 0) ## True
        }
      }
    }
  }

  io.sclLow := (masterEn && mst.sclLow) || (slaveEn && slv.stretch)
  io.sdaLow := (masterEn && mst.sdaLow) || (slaveEn && slv.sdaLow)
  override def dr_busy(): Bool = masterEn && mst.busy
  override def dr_slave_busy(): Bool = slaveEn && slv.active
  override def dr_stretching(): Bool = slaveEn && slv.stretch
  override def dr_scl(): Bool = scl
  override def dr_sda(): Bool = sda
  override def dr_events(): I2cEvents = event
}
