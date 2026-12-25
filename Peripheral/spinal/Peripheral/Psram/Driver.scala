package CPU_TEST.peripheral.Psram

import CPU_TEST.peripheral.Common.{QspiDriver, QspiDriverCfg, QspiMaster, QspiMode}
import spinal.core._

trait PsramDriverApi {
  def dr_init_done(): Bool
  def dr_cmd_ready(): Bool
  def dr_read_req(addr: UInt): Unit
  def dr_read_active(): Bool
  def dr_read_valid(): Bool
  def dr_read_data(prefetch: Bool = True): Bits
  def dr_write_req(addr: UInt): Unit
  def dr_write_active(): Bool
  def dr_write_ready(): Bool
  def dr_write_data(data: Bits): Unit
  def dr_status(): Bool
}

/** QPI 帧层。换帧请求保持到 dr_cmd_ready，数据在 PHY 末次下降沿交接。 */
case class PsramDriver(Qspi: QspiMaster) extends Area with PsramDriverApi {
  private val qspi = new QspiDriver(Qspi, QspiDriverCfg(withDivider = false))
  private val clkHz = ClockDomain.current.frequency.getValue.toLong
  private val resetWait = (clkHz * 30 / 1000000).toInt
  private val tCEM = (clkHz * 3 / 1000000).toInt
  // 同频 PHY 每个 SCK 只占一拍；首段另有 load，帧末保留一拍 CS 低。
  private val wordCycles = 8
  require(tCEM >= 1 + 8 + 6 + wordCycles + 1, "PSRAM read cannot fit in tCEM")

  private object State extends SpinalEnum {
    val init, ready, dummy, firstRead, read, write, endFrame, recover = newElement()
  }
  private val state = Reg(State()) init State.init
  // 初始化和访存互斥，同一计数器先计复位等待，后计每帧 CS 低电平时间。
  private val enterQpi = 7 + resetWait
  private val timer = Reg(UInt(log2Up(enterQpi + 2) bits)) init 0
  private val cmd = Bool()
  private val addr = UInt(24 bits)
  private val isWrite = Bool()
  private val consume = Bool()
  private val readAhead = Bool()
  cmd := False
  addr := 0
  isWrite := False
  consume := False
  readAhead := False

  override def dr_init_done(): Bool = state =/= State.init
  override def dr_cmd_ready(): Bool = state === State.ready
  override def dr_status(): Bool = !dr_cmd_ready() || cmd
  override def dr_read_req(address: UInt): Unit = {
    cmd := True
    addr := address.resized
  }
  override def dr_write_req(address: UInt): Unit = {
    cmd := True
    isWrite := True
    addr := address.resized
  }
  override def dr_read_active(): Bool = state === State.read
  override def dr_read_valid(): Bool = dr_read_active() && qspi.dr_wr_ready()
  override def dr_read_data(prefetch: Bool): Bits = {
    consume := True
    readAhead := prefetch
    qspi.dr_wr_rdata()
  }
  override def dr_write_active(): Bool = state === State.write
  override def dr_write_ready(): Bool = dr_write_active() && qspi.dr_wr_ready() && !closeFrame
  override def dr_write_data(data: Bits): Unit = {
    require(data.getWidth > 0 && data.getWidth <= 32 && data.getWidth % 8 == 0)
    when(dr_write_ready()) {
      qspi.dr_wr_req(data, U(data.getWidth / 4, 8 bits), QspiMode.Qspi, true)
    }
  }

  // 为当前握手、停钟恢复 load、完整数据字和末沿后 CS 保持留出预算。
  // 仅在完整段的末沿或停钟时结束，不截断正在移出的数据。
  private val closeFrame = cmd || timer > tCEM - (1 + 1 + wordCycles + 1)
  private def spiCommand(opcode: Int): Unit = {
    qspi.dr_io_cs(False)
    qspi.dr_wr_req(B(opcode, 8 bits), 8, QspiMode.Spi, true)
  }

  when(state =/= State.init && !Qspi.csn) { timer := timer + 1 }
  switch(state) {
    is(State.init) {
      timer := timer + 1
      switch(timer) {
        is(0) { spiCommand(0x66) }
        is(1, 5) { when(!qspi.dr_wr_ready()) { timer := timer } }
        is(2, 6) { qspi.dr_io_cs(True) }
        is(4) { spiCommand(0x99) }
        is(enterQpi) { spiCommand(0x35) }
        is(enterQpi + 1) {
          timer := timer
          when(qspi.dr_wr_ready()) { state := State.endFrame }
        }
      }
    }
    is(State.ready) {
      when(cmd) {
        // 首拍直接装入 PHY 的 txShift，不再锁存地址并等待下一拍。
        timer := 0
        qspi.dr_io_cs(False)
        val opcode = Mux(isWrite, B(0x38, 8 bits), B(0xEB, 8 bits))
        qspi.dr_wr_req(opcode ## addr.asBits, 8, QspiMode.Qspi, true)
        state := Mux(isWrite, State.write, State.dummy)
      }
    }
    is(State.dummy) {
      when(qspi.dr_wr_ready()) {
        qspi.dr_wr_req(0, 6, QspiMode.Qspi, false)
        state := State.firstRead
      }
    }
    is(State.firstRead) {
      when(qspi.dr_wr_ready()) {
        qspi.dr_wr_req(0, 8, QspiMode.Qspi, false)
        state := State.read
      }
    }
    is(State.read) {
      when(qspi.dr_wr_ready()) {
        // 关帧时当前 RX 仍然有效；未消费且不换帧时停钟保留 RX。
        when(closeFrame || (consume && !readAhead)) {
          state := State.endFrame
        }.elsewhen(consume) {
          qspi.dr_wr_req(0, 8, QspiMode.Qspi, false)
        }
      }
    }
    is(State.write) {
      when(qspi.dr_wr_ready() && closeFrame) { state := State.endFrame }
    }
    is(State.endFrame) {
      qspi.dr_io_cs(True)
      state := State.recover
    }
    is(State.recover) { state := State.ready } // 帧间 CS 至少拉高两拍
  }
}
