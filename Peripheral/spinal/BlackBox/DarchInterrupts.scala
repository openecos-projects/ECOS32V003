package CPU_TEST.BlackBox

import CPU_TEST.Soc.SystemMap
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi.Axi4

case class DarchInterrupts() extends BlackBox {
  setBlackBoxName("darch_irq_flat")
  noIoPrefix()
  val hz = ClockDomain.current.frequency.getValue.toLong
  require(hz >= 1000000 && hz % 1000000 == 0)
  addGeneric("SYS_CLOCK_MHZ", (hz / 1000000).toInt)
  val io = new Bundle {
    val clock, reset = in Bool()
    val sources = in Bits(32 bits)
    val eip, sip, tip = out Bool()
    val axi = slave(Axi4(SystemMap.initiator))
  }
  mapClockDomain(clock = io.clock, reset = io.reset, resetActiveLevel = HIGH)
}
