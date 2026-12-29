package CPU_TEST.peripheral.Atim

import spinal.core._

/** One bidirectional countdown per complementary pair. Cancellation wins over expiry. */
case class DeadTime() extends Component {
  val io = new Bundle {
    val reference, allow = in Bool()
    val ticks = in UInt(16 bits)
    val mainOn, compOn = out Bool()
  }
  val active, target = RegInit(False)
  val left = Reg(UInt(16 bits)) init 0
  active := io.allow
  target := io.reference
  when(!io.allow) { left := 0 }
    .elsewhen(!active || target =/= io.reference) { left := io.ticks }
    .elsewhen(left =/= 0) { left := left - 1 }
  io.mainOn := active && target && left === 0
  io.compOn := active && !target && left === 0
}
