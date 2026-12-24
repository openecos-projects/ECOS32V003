package CPU_TEST.peripheral.Gpio

import CPU_TEST.peripheral.Common.Dio
import spinal.core._
import spinal.lib._

/** 引脚层：oen=1 驱动，输入始终回读实际引脚（含输出模式）。 */
case class GpioDriver(pins: Dio, withInterrupt: Boolean) extends Area {
  private val sample = BufferCC(pins.i, init = B(0, pins.len bits), bufferDepth = 2)
  def dr_input(): Bits = sample
  def dr_output(data: Bits, enable: Bits): Unit = {
    pins.o := data
    pins.oen := enable
  }

  // 两拍同步 + 一拍历史值。首个有效样本仅建立基准，复位时已上拉不算上升沿。
  private val prev = if (withInterrupt) RegNext(sample) else null
  private val valid = if (withInterrupt) Delay(True, 3, init = False) else False
  def dr_rise(): Bits = Mux(valid, sample & ~prev, B(0, pins.len bits))
  def dr_fall(): Bits = Mux(valid, ~sample & prev, B(0, pins.len bits))
}
