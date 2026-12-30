package CPU_TEST.peripheral.Gpio

import CPU_TEST.peripheral.Common.Dio
import spinal.core._
import spinal.lib._

case class GpioDriver(pins: Dio, withInterrupt: Boolean, filter: Bits, divider: UInt) extends Area {
  private val sample = BufferCC(pins.i, init = B(0, pins.len bits), bufferDepth = 2)
  // Three unanimous samples per filtered pin. One shared programmable sample tick.
  private val timer = Reg(UInt(16 bits)) init 0
  private val tick = timer >= divider
  when(tick || !filter.orR) { timer := 0 } otherwise { timer := timer + 1 }
  private val older, previous, stable = Reg(Bits(pins.len bits)) init 0
  private val valid = Delay(True, 3, init = False)
  when(tick || !valid) {
    older := previous; previous := sample
    stable := (stable & (sample | older | previous)) | (sample & older & previous)
  }
  when(!valid) { stable := sample; older := sample; previous := sample }
  private val value = (sample & ~filter) | (stable & filter)
  def dr_input(): Bits = value
  def dr_output(data: Bits, enable: Bits, drain: Bits): Unit = {
    pins.o := data & ~drain
    pins.oen := enable & ~(data & drain)
  }
  private val prev = if (withInterrupt) RegNext(value) else null
  def dr_rise(): Bits = Mux(valid, value & ~prev, B(0, pins.len bits))
  def dr_fall(): Bits = Mux(valid, ~value & prev, B(0, pins.len bits))
}
