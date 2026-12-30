package CPU_TEST.peripheral.Common

import spinal.core._
import spinal.lib._

/** QSPI PHY 配置。
  * @param withDivider true 时生成运行时分频配置寄存器（SCLK 可调）；
  *                    false 时传输期间反相转发系统时钟，空闲停低。
  * @param defaultIo 空闲/不发送时四根 IO 的默认状态，从 bit3 到 bit0：
  *                  1=输出高，0=输出低，-=高阻输入（释放）。
  *                  默认 `M"----"`，即全部释放。
  * @param spiOnly 只生成普通四线 SPI 全双工路径，固定 pin0 发、pin1 收。
  */
case class QspiDriverCfg(
    withDivider: Boolean = true,
    defaultIo: MaskedLiteral = M"----",
    spiOnly: Boolean = false
)

/** 事务模式：
  *   Qspi : 四根并行数据线；write=true 发 4 bit/拍，write=false 收 4 bit/拍。
  *   Spi  : 普通 SPI；MOSI=pin0，MISO=pin1；write=true 同时发 pin0/收 pin1（全双工），
  *          write=false 只收 pin1。
  *   Mdio : 单线双向 pin0；write=true 发 pin0，write=false 收 pin0。
  *   write=false 时收到的数据仍可通过 `dr_wr_rdata()` 读取。
  */
sealed trait QspiMode
object QspiMode {
  case object Qspi extends QspiMode
  case object Spi extends QspiMode
  case object Mdio extends QspiMode
}

trait QspiDriverApi {
  def dr_wr_req(data: Bits, scklen: UInt, mode: QspiMode, write: Boolean): Unit
  /** 空闲或末次下降沿可接收请求；同拍提交可续传，不续传时下一拍再释放片选。 */
  def dr_wr_ready(): Bool
  /** 当前握手沿也是本段最后一个 SCLK 下降沿（区别于已停钟的 idle）。 */
  def dr_wr_last_fall(): Bool
  def dr_wr_rdata(): Bits
  def dr_io_cs(cs: Bool): Unit
  def dr_cfg_div(div: UInt): Unit
}

case class QspiMaster() extends Bundle {
  val csn = Bool()
  val sclk = Bool()
  val io_o = Bits(4 bits)
  val io_i = Bits(4 bits)
  val io_en = Bits(4 bits)
}

/** Mode 0, MSB first, one request and at most 32 bits per direction.
  * Read RX while idle or at the chain boundary, before the next request clears it.
  * SCLK = fclk / (2 * (div + 1)) with divider, fclk otherwise. CS is caller-controlled.
  */
case class QspiDriver(Qspi: QspiMaster, cfg: QspiDriverCfg = QspiDriverCfg(),
                      lateSample: Option[Bool] = None) extends Area with QspiDriverApi {
  // Caller holds the phase for the whole frame. At div=0 late RX coincides with falling SCK.
  require(cfg.withDivider || lateSample.isEmpty)
  private object Phase extends SpinalEnum { val idle, load, active = newElement() }
  private val phase = Reg(Phase()) init Phase.idle
  private val txShift = Reg(Bits(32 bits)) init 0
  private val rxShift = Reg(Bits(32 bits)) init 0
  private val clocksLeft = Reg(UInt(8 bits)) init 0

  private val configuredDiv: UInt = if (cfg.withDivider) {
    val r = Reg(UInt(8 bits)) init 0
    r.allowUnsetRegToAvoidLatch()
    r
  } else U(0, 8 bits)
  private val activeDiv: UInt = if (cfg.withDivider) Reg(UInt(8 bits)) init 0 else U(0, 8 bits)
  private val divider: UInt = if (cfg.withDivider) Reg(UInt(8 bits)) init 0 else U(0, 8 bits)

  // 固定 SPI 不需要模式和方向寄存器，其他用户仍允许逐段切换协议。
  private val modeReg = (!cfg.spiOnly) generate (Reg(Bits(2 bits)) init 0)
  private val writeReg = (!cfg.spiOnly) generate (Reg(Bool()) init False)
  private val txPins = Bits(4 bits)
  private val rxPins = Bits(4 bits)
  if (cfg.spiOnly) {
    txPins := B"0001"
    rxPins := B"0010"
  } else {
    txPins := B"0000"
    rxPins := B"0000"
    switch(modeReg) {
      is(B"00") { // Qspi
        txPins := Mux(writeReg, B"1111", B"0000")
        rxPins := Mux(writeReg, B"0000", B"1111")
      }
      is(B"01") { // Spi: MOSI pin0 / MISO pin1
        txPins := Mux(writeReg, B"0001", B"0000")
        rxPins := B"0010"
      }
      is(B"10") { // Mdio: single-wire pin0
        txPins := Mux(writeReg, B"0001", B"0000")
        rxPins := Mux(writeReg, B"0000", B"0001")
      }
      default {
        txPins := B"0000"
        rxPins := B"0000"
      }
    }
  }
  private val managed = txPins | rxPins
  private val txQuad = (!cfg.spiOnly) generate txPins.andR
  private val rxQuad = (!cfg.spiOnly) generate rxPins.andR
  private val txEnabled = (!cfg.spiOnly) generate txPins.orR
  private val rxEnabled = (!cfg.spiOnly) generate rxPins.orR

  require(cfg.defaultIo.width == 4, "QspiDriverCfg.defaultIo needs four pins")
  private val defaultData = B(cfg.defaultIo.value, 4 bits)
  private val defaultOen = B(cfg.defaultIo.careAbout, 4 bits)

  private val pinData = Reg(Bits(4 bits)) init 0
  private val pinOen = Reg(Bits(4 bits)) init 0
  // 分频模式保存 SCLK 电平；同频模式只保存转发使能，在系统上升沿更新。
  private val sck = Reg(Bool()) init False
  private val csn = Reg(Bool()) init True

  Qspi.io_o := pinData
  Qspi.io_en := pinOen
  if (cfg.withDivider) {
    Qspi.sclk := sck
  } else {
    // 使能只在转发时钟的低相位更新，不用组合请求直接门控时钟。
    // SCLK 只送引脚；内部收发和控制仍共用系统时钟。
    Qspi.sclk := sck && !ClockDomain.current.readClockWire
  }
  Qspi.csn := csn

  private val halfTick = if (cfg.withDivider) divider === activeDiv else True
  private val idle = phase === Phase.idle
  private val lastFall = phase === Phase.active && sck && clocksLeft === 1 && halfTick
  private val ready = idle || lastFall
  private val continueTransfer = False
  private val rxNext = if (cfg.spiOnly) {
    rxShift(30 downto 0) ## Qspi.io_i(1)
  } else {
    val serial = rxShift(30 downto 0) ## (Qspi.io_i & rxPins).orR
    val quad = rxShift(27 downto 0) ## Qspi.io_i
    Mux(rxEnabled, Mux(rxQuad, quad, serial), rxShift)
  }

  override def dr_wr_ready(): Bool = ready
  override def dr_wr_last_fall(): Bool = lastFall
  // 同频时采样与交接在同一沿，末组必须连同之前的 RX 一起返回。
  override def dr_wr_rdata(): Bits = if (!cfg.withDivider) Mux(lastFall, rxNext, rxShift)
    else lateSample.map(late => Mux(late && activeDiv === 0 && lastFall, rxNext, rxShift)).getOrElse(rxShift)
  override def dr_io_cs(cs: Bool): Unit = csn := cs
  override def dr_cfg_div(div: UInt): Unit = {
    require(div.getWidth <= 8, "QSPI divider is 8 bits")
    if (cfg.withDivider) { configuredDiv := div.resized }
  }

  /** 在 ready 拍提交。续传保持 CS 和当前分频，旧 RX 须在本拍取走。
    * 没有合法续传请求时回到 idle，保留 RX 直到下次接收请求。
    */
  override def dr_wr_req(data: Bits, scklen: UInt, mode: QspiMode, write: Boolean): Unit = {
    require(!cfg.spiOnly || (mode == QspiMode.Spi && write), "spiOnly requires full-duplex SPI")
    val quad = mode == QspiMode.Qspi
    val limit = if (quad) 8 else 32
    require(data.getWidth <= 32, "QSPI data is at most 32 bits")
    val (code, tx, rx) = mode match {
      case QspiMode.Qspi => (0, if (write) 15 else 0, if (write) 0 else 15)
      case QspiMode.Spi  => (1, if (write) 1 else 0, 2)
      case QspiMode.Mdio => (2, if (write) 1 else 0, if (write) 0 else 1)
    }
    when(ready && scklen =/= 0 && scklen <= limit) {
      clocksLeft := scklen.resized
      if (!cfg.spiOnly) {
        modeReg := code
        writeReg := Bool(write)
      }
      rxShift := 0
      when(idle) {
        txShift := data.resized
        if (cfg.withDivider) { activeDiv := configuredDiv }
        phase := Phase.load
      }.otherwise {
        // 末次下降沿直接切换方向、装载首位，下一半周期无需再经过 load。
        continueTransfer := True
        pinOen := (defaultOen & ~B(tx | rx, 4 bits)) | B(tx, 4 bits)
        if (write) {
          val bitCount = if (quad) (scklen.resize(6) << 2).resize(6) else scklen.resize(6)
          val word = data.resize(32) |<< (U(32, 6 bits) - bitCount)
          txShift := word
          pinData := (defaultData & ~B(tx, 4 bits)) |
            (if (quad) word(31 downto 28) else word(31).asBits.resize(4))
        } else {
          pinData := defaultData
        }
      }
    }
  }

  // 空闲启动时从已锁存的请求对齐数据。
  private val bitLength = UInt(6 bits)
  bitLength := clocksLeft.resize(6)
  if (!cfg.spiOnly) when(txQuad) { bitLength := (clocksLeft.resize(6) << 2).resized }
  private val alignShift = U(32, 6 bits) - bitLength
  private val aligned = (txShift |<< alignShift).resize(32)

  private def driveHead(word: Bits): Unit = {
    if (cfg.spiOnly) {
      pinData(0) := word(31)
    } else for (i <- 0 until 4) {
      when(txPins(i)) {
        pinData(i) := word(31)
        when(txQuad) { pinData(i) := word(28 + i) }
      }
    }
  }

  private def shiftTx(count: Int): Unit = {
    val next = (txShift |<< count).resize(32)
    txShift := next
    driveHead(next)
  }

  private def fallingEdge(): Unit = {
    when(clocksLeft === 1) {
      when(!continueTransfer) {
        sck := False
        clocksLeft := 0
        phase := Phase.idle
        pinData := defaultData
        pinOen := defaultOen
      }
    }.otherwise {
      clocksLeft := clocksLeft - 1
      if (cfg.spiOnly) {
        shiftTx(1)
      } else when(txEnabled) {
        when(txQuad) { shiftTx(4) } otherwise { shiftTx(1) }
      }
    }
  }

  switch(phase) {
    is(Phase.idle) {
      sck := False
      if (cfg.withDivider) { divider := 0 }
      pinData := defaultData
      pinOen := defaultOen
    }
    is(Phase.load) {
      // Establish data and direction before the first rising edge.
      pinData := defaultData
      pinOen := (defaultOen & ~managed) | txPins
      driveHead(aligned)
      txShift := aligned
      if (cfg.withDivider) { divider := 0 } else { sck := True }
      phase := Phase.active
    }
    is(Phase.active) {
      if (cfg.withDivider) {
        when(halfTick) {
          divider := 0
          sck := !sck
          if (lateSample.isEmpty) {
            when(!sck) { rxShift := rxNext } otherwise { fallingEdge() }
          } else when(sck) { fallingEdge() }
        }.otherwise {
          divider := divider + 1
        }
        lateSample.foreach { late =>
          val sample = Mux(late, sck && divider === 0, halfTick && !sck)
          // A chained request clears RX on this edge and consumes the bypass above.
          when(sample && !continueTransfer) { rxShift := rxNext }
        }
      } else {
        // 此沿取回上一个下降沿发出的数据，并同时推出下一组。
        // 续传时调用者取走 rxNext，dr_wr_req 将新段的移位寄存器清零。
        when(!continueTransfer) { rxShift := rxNext }
        fallingEdge()
      }
    }
  }
}
