package CPU_TEST.BlackBox

import spinal.core._

/** ICS55 single-port SRAM. No reset or initialization on the memory array. */
case class EcosSram(words: Int) extends BlackBox {
  val mux = words match {
    case 512 => 4
    case 2048 | 3072 => 8
    case _ => throw new IllegalArgumentException(s"No ICS55 32-bit SRAM view for $words words")
  }
  setBlackBoxName(s"ics55_ecos_sram_${words}x32_m$mux")
  noIoPrefix()
  val io = new Bundle {
    val CLK, CEB, GWEB, MARE = in Bool()
    val MAR = in Bits(4 bits)
    val A = in UInt(log2Up(words) bits)
    val D, WEB = in Bits(32 bits)
    val Q = out Bits(32 bits)
  }
  mapClockDomain(clock = io.CLK)
}
