package CPU_TEST.peripheral.Mux

import CPU_TEST.peripheral.Common.Dio
import spinal.core._
import spinal.lib._

/** 只连接普通数字 IO。每个 pad 的数据和输出使能共用选择器，输入独立回送。 */
case class MuxDriver(pad: Dio, function: Vec[Dio], cfg: MuxConfig) extends Area {
  private val padIn = if (cfg.withInputSync) BufferCC(pad.i, init = B(0, cfg.pinCount bits)) else pad.i
  private val padOut, padOen = Bits(cfg.pinCount bits)
  private val data, enable = Bits(cfg.functionCount bits)
  for (f <- function.indices) {
    data(f) := function(f).o(0)
    enable(f) := function(f).oen(0)
  }

  // 断开时选择最高位：输出释放，输入取该功能的静态空闲电平。
  def dr_output(pin: Int, sel: Bits, blank: Bool): Unit = {
    val drive = !blank && sel.asUInt =/= cfg.outputDisconnect
    padOut(pin) := drive && (False ## data)(sel.asUInt)
    padOen(pin) := drive && (False ## enable)(sel.asUInt)
  }

  def dr_input(slot: Int, sel: Bits): Unit = {
    val idle = if (cfg.disconnectedHigh.contains(slot)) True else False
    val table = if (cfg.legacyInputs && cfg.pinCount > 16)
      padIn(cfg.pinCount-1 downto 16) ## idle ## padIn(15 downto 0)
    else idle ## padIn
    function(slot).i(0) := Mux(sel.asUInt === cfg.inputDisconnect, idle, table(sel.asUInt.resize(log2Up(table.getWidth))))
  }

  if (cfg.withOutputRegister) {
    pad.o := RegNext(padOut) init 0
    pad.oen := RegNext(padOen) init 0
  } else {
    pad.o := padOut
    pad.oen := padOen
  }
}
