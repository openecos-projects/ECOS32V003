package CPU_TEST.peripheral.Mux

import CPU_TEST.peripheral.Common.Dio
import spinal.core._

case class MuxConfig(pinCount: Int = 17, functionCount: Int = 32,
                     withInputSync: Boolean = false, withOutputRegister: Boolean = false,
                     resetSlots: Seq[Int] = Nil, disconnectedHigh: Set[Int] = Set.empty,
                     reservedOutput: Option[Int] = None, legacyInputs: Boolean = false) {
  require(pinCount >= 1 && pinCount <= 64, "OUT_SEL must fit below IN_SEL at 0x100")
  require(functionCount >= 1 && functionCount <= 255, "0xff is reserved for disconnect")
  require(resetSlots.size <= pinCount && resetSlots.distinct.size == resetSlots.size)
  require(resetSlots.forall(f => f >= 0 && f < functionCount))
  require(disconnectedHigh.forall(f => f >= 0 && f < functionCount))
  // An expanded matrix may reserve the old OUT_SEL disconnect code as an undriven slot.
  val outputDisconnect = reservedOutput.getOrElse(functionCount)
  require(outputDisconnect >= 0 && outputDisconnect <= functionCount)
  require(resetSlots.nonEmpty || outputDisconnect >= pinCount.min(functionCount))
  require(!resetSlots.contains(outputDisconnect))
  val outputWidth = log2Up(functionCount + 1)
  val inputDisconnect = if (legacyInputs) 16 else pinCount
  def inputCode(pin: Int): Int = if (legacyInputs && pin >= 16) pin+1 else pin
  val inputCount = inputCode(pinCount)
  val inputWidth = log2Up(inputCount.max(inputDisconnect) + 1)
}

trait MuxCoreApi {
  def cr_out_sel(pin: Int)(data: Bits, write: Bool): Bits
  def cr_in_sel(slot: Int)(data: Bits, write: Bool): Bits
}

case class MuxCore(pad: Dio, function: Vec[Dio], cfg: MuxConfig) extends Area with MuxCoreApi {
  private val driver = MuxDriver(pad, function, cfg)
  // A reset route pairs pad p with one function in both directions. Unpaired ends disconnect.
  private val slots = if (cfg.resetSlots.isEmpty) 0 until cfg.pinCount.min(cfg.functionCount) else cfg.resetSlots
  private val outputs = Vec.tabulate(cfg.pinCount) { p =>
    val slot = slots.lift(p).getOrElse(cfg.outputDisconnect)
    Reg(Bits(cfg.outputWidth bits)) init slot
  }
  private val inputs = Vec.tabulate(cfg.functionCount) { f =>
    val pin = slots.indexOf(f)
    Reg(Bits(cfg.inputWidth bits)) init (if (pin < 0) cfg.inputDisconnect else cfg.inputCode(pin))
  }
  val outLocks = Reg(Bits(cfg.pinCount bits)) init 0
  val inLocks = Reg(Bits(cfg.functionCount bits)) init 0
  val invalid = RegInit(False)
  private val bad = False
  private val clear = Bool()
  invalid := (invalid && !clear) || bad
  def clearFault(data: Bits, write: Bool): Unit = clear := (write && data(0))
  private val blank = Reg(Bits(cfg.pinCount bits)) init 0
  blank := 0
  // Disable before changing the physical select, and keep the pad released
  // through the following edge. Register readback tracks the requested route.
  val settling = RegNext(blank) init 0
  for (p <- outputs.indices) {
    val initialSlot: Int = slots.lift(p).getOrElse(cfg.outputDisconnect)
    val physical = RegNextWhen(outputs(p),blank(p)) init B(initialSlot,cfg.outputWidth bits)
    driver.dr_output(p, physical, blank(p) || settling(p))
  }
  for (f <- inputs.indices) driver.dr_input(f, inputs(f))

  private def select(reg: Bits, count: Int, disconnect: Int, data: Bits, write: Bool): Bits = {
    // 比较完整的低字节，再缩窄存储；源数量为 2 的幂时也能显式断开。
    when(write) {
      when(data(7 downto 0).asUInt >= count && data(7 downto 0) =/= 255 && data(7 downto 0).asUInt =/= disconnect) { bad := True }
      reg := Mux(data(7 downto 0).asUInt < count, data(reg.getWidth - 1 downto 0), B(disconnect, reg.getWidth bits))
    }
    reg
  }

  override def cr_out_sel(pin: Int)(data: Bits, write: Bool): Bits = {
    val update = write && !outLocks(pin)
    when(update && data(7 downto 0) =/= outputs(pin).resize(8)) { blank(pin) := True }
    select(outputs(pin), cfg.functionCount, cfg.outputDisconnect, data, update)
  }

  override def cr_in_sel(slot: Int)(data: Bits, write: Bool): Bits =
    select(inputs(slot), cfg.inputCount, cfg.inputDisconnect, data, write && !inLocks(slot))
}
