package CPU_TEST.peripheral.Spi

import CPU_TEST.peripheral.Common.Dio
import spinal.core._
import spinal.lib._

case class SpiPins() extends Bundle {
  val sck, csn, mosi, miso = Dio(1)
}

/** 四线全双工，Mode 0，MSB first。主从共用计数器和收发移位器，只有系统时钟域。 */
case class SpiDriver(spi: SpiPins, slaveMode: Bool, cs: Bool, loopback: Bool, length: UInt,
                     div: UInt) extends Area {
  // 主机保留一拍装载；分频只在 DATA 写握手时锁存。
  private val load, active, sck = RegInit(False)
  private val activeDiv, divider = Reg(UInt(8 bits)) init 0
  private val tick = active && divider === activeDiv
  private val masterFall = tick && sck
  load := False
  when(load) { active := True }
  when(tick) {
    divider := 0
    sck := !sck
  } elsewhen(active) { divider := divider + 1 }

  // 外部 SCK 高、低各至少 4 拍。原始 CSN 只用于立即关断 MISO，不参与状态更新。
  private val extCs = BufferCC(spi.csn.i.asBool, init = True)
  private val extSck = BufferCC(spi.sck.i.asBool, init = False)
  private val extMosi = BufferCC(spi.mosi.i.asBool, init = False)
  private val prevSck = RegNext(extSck) init False
  private val selected = slaveMode && !extCs
  private val slaveRise = selected && extSck && !prevSck
  private val slaveFall = selected && !extSck && prevSck
  private val partial = RegInit(False)

  private val pos = Reg(UInt(5 bits)) init 0
  private val msb = (length - 1).resize(5)
  private val last = pos === msb
  private val txShift, rxShift = Reg(Bits(32 bits)) init 0
  private val txBit = txShift(msb)
  private val sample = Mux(slaveMode, extMosi, Mux(loopback, txBit, spi.miso.i.asBool))
  private val incoming = Mux(pos === 0, B(0, 31 bits), rxShift(30 downto 0)) ## sample
  when((tick && !sck) || slaveRise) { rxShift := incoming }

  // 从机末位在上升沿即有效，之后撤销 CSN 不算短帧；最后一位仍保持到下降沿。
  when(slaveRise) { partial := !last }
  // 从机 TX 只有一个预装字。连续 CS 下，首个物理上升沿可能仍在两级同步器内，
  // 刚写入的值不能立即覆盖当前字；停钟为低且留够建立时间时仍可换字。
  private val preload = Reg(Bits(32 bits)) init 0
  private val settling = Reg(Bits(2 bits)) init 0
  settling := settling(0) ## False
  when(!slaveMode) { preload := 0 }
  when(slaveMode && !selected) {
    partial := False
    pos := 0
  }
  when(slaveMode && (!selected || (!partial && !extSck && !settling.orR))) {
    txShift := preload
  }
  when(masterFall || slaveFall) {
    when(last || (slaveFall && !partial)) {
      pos := 0
      txShift := preload
      active := False
    } otherwise {
      pos := pos + 1
      txShift := txShift |<< 1
    }
  }

  spi.sck.o := sck.asBits
  spi.csn.o := (!cs).asBits
  spi.mosi.o := (active && txBit).asBits
  for (pin <- Seq(spi.sck, spi.csn, spi.mosi)) pin.oen := (!slaveMode).asBits
  spi.miso.o := (slaveMode && txBit).asBits
  spi.miso.oen := (selected && !spi.csn.i.asBool).asBits

  def dr_write(data: Bits): Unit = {
    when(slaveMode) {
      preload := data
      settling := B"01"
    } otherwise {
      load := True
      activeDiv := div
      txShift := data
    }
  }
  def dr_busy(): Bool = load || active || selected
  def dr_done(): Bool = (masterFall || slaveRise) && last
  def dr_data(): Bits = Mux(slaveMode, incoming, rxShift)
  def dr_frame_error(): Bool = !selected && partial
}
