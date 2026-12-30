package CPU_TEST.peripheral.Gpio

import CPU_TEST.peripheral.Common.Dio
import spinal.core._

/** 软件可见状态只保存在这里；总线提供已经按字节处理的写数据和提交脉冲。 */
case class GpioCore(pins: Dio, withInterrupt: Boolean) extends Area {
  private val drain, filter, locks, high, low = Reg(Bits(pins.len bits)) init 0
  private val divider = Reg(Bits(16 bits)) init 0
  private val driver = GpioDriver(pins, withInterrupt, filter, divider.asUInt)
  private val output = Reg(Bits(pins.len bits)) init 0
  private val enable = Reg(Bits(pins.len bits)) init 0
  driver.dr_output(output, enable, drain)
  def toggle(data: Bits, write: Bool): Unit = when(write) { output := output ^ data.resize(pins.len) }
  def lock(data: Bits, write: Bool): Unit = when(write) { locks := locks | data.resize(pins.len) }
  def locked: Bits = locks
  def div(data: Bits, write: Bool): Bits = rw(divider,data,write && !locks.orR)
  private def cfg(reg: Bits, data: Bits, write: Bool): Bits = {
    when(write) { reg := (reg & locks) | (data.resize(pins.len) & ~locks) }
    reg
  }
  def openDrain(data: Bits, write: Bool): Bits = cfg(drain,data,write)
  def debounce(data: Bits, write: Bool): Bits = cfg(filter,data,write)
  def highLevel(data: Bits, write: Bool): Bits = rw(high,data,write)
  def lowLevel(data: Bits, write: Bool): Bits = rw(low,data,write)

  private def rw(reg: Bits, data: Bits, write: Bool): Bits = {
    when(write) { reg := data.resized }
    reg
  }
  def cr_data_out(data: Bits, write: Bool): Bits = rw(output, data, write)
  def cr_data_in(): Bits = driver.dr_input()
  def eventRise: Bits = driver.dr_rise()
  def eventFall: Bits = driver.dr_fall()
  def cr_output_enable(data: Bits, write: Bool): Bits = cfg(enable, data, write)
  def cr_data_set(data: Bits, write: Bool): Unit = when(write) { output := output | data.resize(pins.len) }
  def cr_data_clr(data: Bits, write: Bool): Unit = when(write) { output := output & ~data.resize(pins.len) }

  private val irq = if (withInterrupt) new Area {
    val rise = Reg(Bits(pins.len bits)) init 0
    val fall = Reg(Bits(pins.len bits)) init 0
    val intRise = Reg(Bits(pins.len bits)) init 0
    val intFall = Reg(Bits(pins.len bits)) init 0
  } else null

  // 使能只屏蔽 IRQ，不屏蔽事件记录；同拍 W1C 与新边沿冲突时新边沿优先。
  private def flag(reg: Bits, event: Bits, data: Bits, write: Bool): Bits = {
    val clear = Mux(write, data.resize(pins.len), B(0, pins.len bits))
    reg := (reg & ~clear) | event
    reg
  }
  def cr_rise_flag(data: Bits, write: Bool): Bits = flag(irq.rise, driver.dr_rise(), data, write)
  def cr_fall_flag(data: Bits, write: Bool): Bits = flag(irq.fall, driver.dr_fall(), data, write)
  def cr_int_rise(data: Bits, write: Bool): Bits = rw(irq.intRise, data, write)
  def cr_int_fall(data: Bits, write: Bool): Bits = rw(irq.intFall, data, write)
  def cr_irq(): Bool = if (withInterrupt) ((irq.rise & irq.intRise) | (irq.fall & irq.intFall) | (high & cr_data_in()) | (low & ~cr_data_in())).orR else False
}
