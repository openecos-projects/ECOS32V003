package CPU_TEST.peripheral.Uart

import CPU_TEST.peripheral.Common.Dio
import spinal.core._
import spinal.lib._

case class AxiUartIo() extends Bundle {
  val tx, rx = Dio(1)
}

trait UartDriverApi {
  def dr_cfg_clkdiv(div: UInt): Unit
  def dr_write_ready(): Bool
  def dr_write_data(data: Bits): Unit
  def dr_read_valid(): Bool
  def dr_read_data(): Bits
  def dr_frame_error(): Bool
  def dr_rx_idle(): Bool
}

/** 全双工 8N1，LSB first。接收和错误均为当拍事件，缓存和清除策略由 Core 决定。 */
case class UartDriver(dio: AxiUartIo, idleBitTimes: Int = 0) extends Area with UartDriverApi {
  dio.tx.oen := 1
  dio.rx.oen := 0
  dio.rx.o := 1
  private val rx = BufferCC(dio.rx.i.asBool, init = True)
  private val prevRx = RegNext(rx) init True
  private val start = prevRx && !rx
  private val txLeft, rxLeft = Reg(UInt(4 bits)) init 0
  def receiving: Bool = rxLeft =/= 0 || start
  private val txTimer, rxTimer = Reg(UInt(16 bits)) init 0

  // 同一拍允许从空闲开始新帧，首位和后续位使用同一分频。
  private val activeDiv = Reg(UInt(16 bits)) init 2
  private val div = UInt(16 bits)
  override def dr_cfg_clkdiv(value: UInt): Unit = {
    val idle = txLeft === 0 && rxLeft === 0
    val target = Mux(value < 2, U(2, 16 bits), value)
    div := Mux(idle, target, activeDiv)
    when(idle) { activeDiv := target }
  }

  private val txShift = Reg(Bits(9 bits)) init B"111111111"
  dio.tx.o := txShift(0).asBits
  override def dr_write_ready(): Bool = txLeft === 0
  override def dr_write_data(data: Bits): Unit = {
    txShift := data(7 downto 0) ## False
    txLeft := 10
    txTimer := div
  }
  when(txLeft =/= 0) {
    when(txTimer === 0) {
      txTimer := div
      txLeft := txLeft - 1
      txShift := True ## txShift(8 downto 1)
    } otherwise { txTimer := txTimer - 1 }
  }

  private val rxShift = Reg(Bits(8 bits)) init 0
  private val stop = rxLeft === 1 && rxTimer === 0
  override def dr_read_valid(): Bool = stop && rx
  override def dr_read_data(): Bits = rxShift
  override def dr_frame_error(): Bool = stop && !rx

  // 复用 RX 位定时器：停止位采样成功后计空闲位，新起始沿取消等待。
  private val idleEvent = Bool(); idleEvent := False
  override def dr_rx_idle(): Bool = idleEvent
  if (idleBitTimes > 0) {
    val remaining = Reg(UInt(log2Up(idleBitTimes + 1) bits)) init 0
    when(dr_read_valid()) { remaining := idleBitTimes }
    when(rxLeft === 0) {
      when(start) { remaining := 0 } elsewhen(remaining =/= 0) {
        when(rxTimer === 0) {
          rxTimer := div
          remaining := remaining - 1
          idleEvent := remaining === 1
        } otherwise { rxTimer := rxTimer - 1 }
      }
    }
  }
  when(rxLeft === 0) {
    when(start) {
      rxTimer := (div - 1)(15 downto 1).resize(16)
      rxLeft := 10
    }
  } elsewhen(rxTimer === 0) {
    rxTimer := div
    rxLeft := rxLeft - 1
    when(rxLeft === 10) {
      when(rx) { rxLeft := 0 } // 半位处已恢复高电平：假起始
    } elsewhen(rxLeft =/= 1) {
      rxShift := rx ## rxShift(7 downto 1)
    }
  } otherwise { rxTimer := rxTimer - 1 }
}
