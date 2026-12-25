package CPU_TEST.BlackBox

import spinal.core._

/** ICS55 single-port SRAM. No reset or initialization on the memory array. */
case class EcosSram512x32() extends BlackBox {
  setBlackBoxName("ics55_ecos_sram_512x32_m4")
  noIoPrefix()
  val io = new Bundle {
    val CLK, CEB, GWEB, MARE = in Bool()
    val MAR = in Bits(4 bits)
    val A = in UInt(9 bits)
    val D, WEB = in Bits(32 bits)
    val Q = out Bits(32 bits)
  }
  mapClockDomain(clock = io.CLK)
}
