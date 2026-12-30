package CPU_TEST.peripheral.Rcc

import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

/** Always-on side of a leaf. The upstream MMIO decoder allows one outstanding
  * transaction per direction. Even a partial AW/W pair holds the leaf awake.
  */
class RccPort(leaf: AxiLite4, running: Bool, released: Bool,
              ranges: Seq[(Int, Int)] = Nil) extends Area {
  val bus = AxiLite4(PeripheralConfig.Axi4LiteCfg)
  val open = running && released
  leaf.ar << bus.ar.continueWhen(open)
  leaf.aw << bus.aw.continueWhen(open)
  leaf.w << bus.w.continueWhen(open)
  bus.r << leaf.r.continueWhen(open)
  bus.b << leaf.b.continueWhen(open)
  // Factory-backed slaves ignore unmapped words and otherwise return OKAY.
  // Retain the address verdict through stalls. The address itself is never
  // truncated or redirected, so a hole cannot alias a side-effecting register.
  if (ranges.nonEmpty) {
    def invalid(addr: UInt): Bool = {
      val offset = addr(11 downto 0)
      !ranges.map { case (lo, end) =>
        if (lo == 0) offset < end else offset >= lo && offset < end
      }.reduce(_ || _)
    }
    val badRead = RegNextWhen(invalid(bus.ar.addr), bus.ar.fire) init False
    val badWrite = RegNextWhen(invalid(bus.aw.addr), bus.aw.fire) init False
    when(badRead) { bus.r.resp := B"10"; bus.r.data := 0 }
    when(badWrite) { bus.b.resp := B"10" }
  }
  val reading, writing = RegInit(False)
  when(bus.r.fire) { reading := False }
  when(bus.b.fire) { writing := False }
  when(bus.ar.fire) { reading := True }
  when(bus.aw.fire || bus.w.fire) { writing := True }
  val access = reading || writing || bus.ar.valid || bus.aw.valid || bus.w.valid
}
