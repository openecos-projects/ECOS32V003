package CPU_TEST.peripheral.Common

import spinal.core._

/** Optional metadata for a synchronous TRGO -> ITR0 link. The data wire also serves as the gate level. */
case class TimerCascade() extends Bundle {
  val itr0IsPulse, itr1IsPulse = in Bool()
  val trgoIsPulse = out Bool()
}

object TimerCascade {
  // Reset, update and CC1 are events; enable and OCxREF are levels.
  def isPulse(cr2: Bits): Bool = {
    val mms = cr2(6 downto 4).asUInt
    mms === 0 || mms === 2 || mms === 3
  }
}
