package CPU_TEST.peripheral.Sram

import CPU_TEST.BlackBox.EcosSram
import spinal.core._

/** 同步单端口：每拍至多一次访问，字地址和字节使能均为正逻辑。 */
case class SramDriver(words: Int) extends Area {
  val ram = EcosSram(words).setName("ram")
  private val pins = ram.io
  pins.MARE := RegNext(False) init False
  pins.MAR := RegNext(B"1000") init B"1000"

  def dr_access(read: Bool, write: Bool, word: UInt, data: Bits, strb: Bits): Unit = {
    val store = write && strb.orR
    val mask = Bits(32 bits)
    for (i <- 0 until 4) mask(8 * i, 8 bits) := B(8 bits, default -> !(store && strb(i)))
    pins.CEB := RegNext(!(read || store)) init True
    pins.GWEB := RegNext(!store) init True
    pins.A := RegNext(word)
    pins.D := RegNext(data)
    pins.WEB := RegNext(mask) init B(32 bits, default -> True)
  }

  // 同步宏在命令寄存后的下一沿执行；再过一沿采样 Q，不做组合旁路。
  private val readData = RegNext(pins.Q)
  def dr_read_data(): Bits = readData
}
