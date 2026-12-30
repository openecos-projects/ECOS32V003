package CPU_TEST.peripheral.Spi

import CPU_TEST.peripheral.Common.Dio
import spinal.core._
import spinal.lib._

case class SpiPins() extends Bundle {
  val sck, csn, mosi, miso = Dio(1)
  val extraCs = Dio(3)
}

/** Mode 0..3 in the system clock domain. The internal SCK phase is idle low. */
case class SpiDriver(spi: SpiPins, slaveMode: Bool, cs: Bool, loopback: Bool, length: UInt,
                     div: UInt, cpol: Bool, cpha: Bool, lsb: Bool, autoCs: Bool, timing: Bits, select: UInt,
                     keep: Bool, threeWire: Bool, drive: Bool) extends Area {
  private val load, active, phase, holding = RegInit(False)
  private val activeDiv, divider, delay = Reg(UInt(8 bits)) init 0
  private val tick = active && divider === activeDiv
  private val masterTrail = tick && phase
  when(load || holding) {
    when(delay === 0) {
      active := load; load := False; holding := False
    } otherwise { delay := delay - 1 }
  }
  when(tick) { divider := 0; phase := !phase }
    .elsewhen(active) { divider := divider + 1 }

  private val extCs = BufferCC(spi.csn.i.asBool, init = True)
  private val extSck = BufferCC(spi.sck.i.asBool, init = False) ^ cpol
  private val extMosi = BufferCC(spi.mosi.i.asBool, init = False)
  private val prevSck = RegNext(extSck) init False
  private val selected = slaveMode && !extCs
  private val lead = selected && extSck && !prevSck
  private val trail = selected && !extSck && prevSck
  private val partial = RegInit(False)
  private val pos = Reg(UInt(5 bits)) init 0
  private val msb = (length - 1).resize(5)
  private val last = pos === msb
  private val txShift, rxShift = Reg(Bits(32 bits)) init 0
  private val txBit = Mux(lsb,txShift(0),txShift(msb))
  private val sample = Mux(slaveMode, extMosi, Mux(loopback, txBit, Mux(threeWire,spi.mosi.i.asBool,spi.miso.i.asBool)))
  private val prior = Mux(pos === 0, B(0,32 bits),rxShift)
  private val incoming = Bits(32 bits)
  incoming := prior(30 downto 0) ## sample
  when(lsb) { incoming := prior; incoming(pos) := sample }
  val slaveSample = Mux(cpha, trail, lead)
  val sampleEdge = (tick && phase === cpha) || slaveSample
  when(sampleEdge) { rxShift := incoming }
  // CRC-16/CCITT-FALSE over wire order, independently for both directions.
  val crcEnable, crcClear = Bool()
  def checksum(bit: Bool): Bits = {
    val crc = Reg(Bits(16 bits)) init 65535
    when(crcClear) { crc := 65535 }
      .elsewhen(crcEnable && sampleEdge) {
        crc := (crc |<< 1) ^ Mux(crc.msb ^ bit,B(0x1021,16 bits),B(0,16 bits))
      }
    crc
  }
  val checksums = checksum(sample) ## checksum(txBit)
  when(lead) { partial := cpha || !last }
  when(trail && cpha && last) { partial := False }
  private val preload = Reg(Bits(32 bits)) init 0
  private val settling = Reg(Bits(2 bits)) init 0
  settling := settling(0) ## False
  when(!slaveMode) { preload := 0 }
  when(slaveMode && !selected) { partial := False; pos := 0 }
  when(slaveMode && (!selected || (!partial && !extSck && !settling.orR))) { txShift := preload }
  // CPHA=1 launches on leading edges, holding data until the next leading edge.
  private val launched = RegInit(False)
  when((tick && !phase) || lead) { launched := txBit }
  when(masterTrail || trail) {
    when(last) {
      pos := 0; txShift := preload; active := False
      when(masterTrail && autoCs) { holding := True; delay := timing(15 downto 8).asUInt }
    } otherwise {
      pos := pos + 1
      txShift := Mux(lsb,txShift |>> 1,txShift |<< 1)
    }
  }
  val masterBusy = load || active || holding
  spi.sck.o := (phase ^ cpol).asBits
  // One registered select, including the handoff between queued words.
  val automaticSelect = RegInit(False)
  when(!masterBusy && !keep || (holding && delay === 0 && !keep)) { automaticSelect := False }
  val asserted = Mux(autoCs,automaticSelect,cs)
  spi.csn.o := (!(asserted && select === 0)).asBits
  spi.extraCs.oen := B(3 bits,default -> !slaveMode)
  for (i <- 0 until 3) spi.extraCs.o(i) := !(asserted && select === i+1)
  val slaveDrive = selected && !spi.csn.i.asBool
  spi.mosi.o := Mux(cpha,launched,(slaveMode || load || active) && txBit).asBits
  for (pin <- Seq(spi.sck,spi.csn)) pin.oen := (!slaveMode).asBits
  spi.mosi.oen := Mux(threeWire,drive && Mux(slaveMode,slaveDrive,asserted),!slaveMode).asBits
  spi.miso.o := (slaveMode && Mux(cpha,launched,txBit)).asBits
  spi.miso.oen := (slaveDrive && !threeWire).asBits

  def dr_write(data: Bits): Unit = {
    when(slaveMode) { preload := data; settling := B"01" }
    .otherwise {
      automaticSelect := autoCs; load := True; delay := timing(7 downto 0).asUInt
      activeDiv := div; txShift := data
    }
  }
  def dr_busy(): Bool = masterBusy || selected
  def dr_done(): Bool = (masterTrail || slaveSample) && last
  def dr_data(): Bits = Mux(slaveMode || cpha, incoming, rxShift)
  def dr_frame_error(): Bool = !selected && partial
}
