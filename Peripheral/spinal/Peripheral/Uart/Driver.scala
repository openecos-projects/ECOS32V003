package CPU_TEST.peripheral.Uart

import CPU_TEST.peripheral.Common.Dio
import spinal.core._
import spinal.lib._

case class AxiUartIo() extends Bundle {
  val tx, rx, rts, cts, ck = Dio(1)
}

/** LSB first. CLOCK is an optional transmit data-bit clock, idle low. */
case class UartDriver(dio: AxiUartIo, idleBitTimes: Int = 0) extends Area {
  val format = Bits(11 bits)
  val synchronous = format(10)
  val fraction = UInt(8 bits)
  val stopRx = Bool()
  val txLeft, rxLeft = Reg(UInt(4 bits)) init 0
  val transmitting = txLeft =/= 0
  val half = format(8)
  val rx = BufferCC(Mux(half, dio.tx.i.asBool, dio.rx.i.asBool), init = True)
  val prevRx = RegNext(rx) init True
  val older = RegNext(prevRx) init True
  val start = !synchronous && prevRx && !rx && !(half && transmitting)
  def receiving: Bool = rxLeft =/= 0 || start
  val ctsN = BufferCC(dio.cts.i.asBool, init = True)
  val canSend = !format(6) || !ctsN
  val width = format(1 downto 0).mux(1 -> U(7,4 bits), 2 -> U(9,4 bits), default -> U(8,4 bits))
  val parity = format(2)
  val parityAt = width + 1
  val stopAt = parityAt + parity.asUInt
  val frameSize = stopAt + 1 + format(4).asUInt
  val txTimer, rxTimer = Reg(UInt(17 bits)) init 0
  val activeDiv = Reg(UInt(16 bits)) init 2
  val div = UInt(16 bits)
  def dr_cfg_clkdiv(value: UInt): Unit = {
    val idle = !transmitting && rxLeft === 0
    val target = Mux(value < 2, U(2,16 bits), value)
    div := Mux(idle,target,activeDiv)
    when(idle) { activeDiv := target }
  }
  val txAcc,rxAcc = Reg(UInt(8 bits)) init 0
  def reload(timer: UInt, acc: UInt): Unit = {
    val sum = acc +^ fraction
    acc := sum.resize(8)
    timer := div +^ sum.msb.asUInt
  }
  val txShift = Reg(Bits(13 bits)) init B(8191,13 bits)
  val sendingBreak = RegInit(False)
  def sendBreak(): Unit = {
    txShift := 0; txLeft := 14; sendingBreak := True; reload(txTimer,txAcc)
  }
  val txIndex = frameSize - txLeft
  val ck = RegInit(False)
  val ckRise = transmitting && !sendingBreak && txTimer === (div.resize(17) |>> 1) && txIndex >= 1 && txIndex <= width
  when(!transmitting || txTimer === 0) { ck := False }
    .elsewhen(ckRise) { ck := True }
  dio.ck.o := ck.asBits; dio.ck.oen := (format(9) || synchronous).asBits
  dio.tx.o := (txShift(0) && !half).asBits
  dio.tx.oen := (!half || (transmitting && !txShift(0))).asBits
  dio.rx.oen := 0; dio.rx.o := 0
  dio.cts.oen := 0; dio.cts.o := 0
  dio.rts.o := stopRx.asBits; dio.rts.oen := format(7).asBits
  def dr_write_ready(): Bool = !transmitting && canSend && !(half && receiving)
  def dr_write_data(data: Bits): Unit = {
    val payload = data.resize(9)
    val masked = Mux(width === 7, payload & B(127,9 bits), Mux(width === 8,payload & B(255,9 bits),payload))
    val frame = Bits(13 bits)
    frame := B(8191,13 bits)
    frame(0) := False
    frame(7 downto 1) := masked(6 downto 0)
    when(width >= 8) { frame(8) := masked(7) }
    when(width === 9) { frame(9) := masked(8) }
    when(parity) { frame(parityAt) := masked.xorR ^ format(3) }
    txShift := frame; txLeft := frameSize
    reload(txTimer,txAcc)
  }
  when(transmitting) {
    when(txTimer === 0) {
      when(txLeft =/= 1) { reload(txTimer,txAcc) } otherwise { sendingBreak := False }
      txLeft := txLeft - 1
      txShift := True ## txShift(12 downto 1)
    } otherwise { txTimer := txTimer - 1 }
  }

  // Optional LIN-style long low detector. Re-arm only after a high sample.
  val monitorBreak = Bool()
  val lowTimer = Reg(UInt(17 bits)) init 0
  val lowBits = Reg(UInt(4 bits)) init 0
  val breakDetected = monitorBreak && !rx && lowBits === 10 && lowTimer === div.resize(17)
  when(!monitorBreak || rx || (half && transmitting)) { lowTimer := 0; lowBits := 0 }
    .elsewhen(lowBits < 11) {
      when(lowTimer === div.resize(17)) { lowTimer := 0; lowBits := lowBits + 1 }
        .otherwise { lowTimer := lowTimer + 1 }
    }
  val vote = format(5) && div >= 5
  val sample = Mux(vote,(rx && prevRx) || (rx && older) || (prevRx && older),rx)
  val rxShift = Reg(Bits(9 bits)) init 0
  val rxIndex = frameSize - rxLeft
  val sampling = rxLeft =/= 0 && rxTimer === 0
  val badParity, badStop = RegInit(False)
  val noise = sampling && vote && ((rx ^ prevRx) || (rx ^ older))
  val parityError = sampling && parity && rxIndex === parityAt && (sample ^ rxShift.xorR ^ format(3))
  def dr_frame_error(): Bool = sampling && rxIndex >= stopAt && !sample
  // Synchronous master: the peer must present bit 0 before the first CK
  // rising edge and change each subsequent bit on the falling edge.
  val syncWord = Reg(Bits(9 bits)) init 0
  when(synchronous && ckRise) { syncWord(txIndex - 1) := dio.rx.i(0) }
  val syncDone = RegNext(synchronous && ckRise && txIndex === width) init False
  def dr_read_valid(): Bool = syncDone || (sampling && rxLeft === 1 && sample && !badStop && !badParity)
  def dr_read_data(): Bits = Mux(synchronous,syncWord & Mux(width === 7,B(127,9 bits),Mux(width === 8,B(255,9 bits),B(511,9 bits))),rxShift)
  val idleEvent = Bool(); idleEvent := False
  def dr_rx_idle(): Bool = idleEvent
  if (idleBitTimes > 0) {
    val remaining = Reg(UInt(log2Up(idleBitTimes + 1) bits)) init 0
    when(dr_read_valid()) { remaining := idleBitTimes }
    when(rxLeft === 0) {
      when(start) { remaining := 0 } elsewhen(remaining =/= 0) {
        when(rxTimer === 0) {
          reload(rxTimer,rxAcc); remaining := remaining - 1
          idleEvent := remaining === 1
        } otherwise { rxTimer := rxTimer - 1 }
      }
    }
  }
  when(rxLeft === 0) {
    when(start) {
      rxTimer := ((div.resize(17) - 1) |>> 1) + vote.asUInt
      rxAcc := 0; rxLeft := frameSize; rxShift := 0; badParity := False; badStop := False
    }
  } elsewhen(sampling) {
    reload(rxTimer,rxAcc); rxLeft := rxLeft - 1
    when(rxIndex === 0) { when(sample) { rxLeft := 0 } }
    .elsewhen(rxIndex <= width) { rxShift(rxIndex - 1) := sample }
    .elsewhen(parityError) { badParity := True }
    .elsewhen(dr_frame_error()) { badStop := True }
  } otherwise { rxTimer := rxTimer - 1 }
}
