package CPU_TEST.peripheral.Rcc

import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

/** Always-on side of a leaf. The upstream MMIO decoder allows one outstanding
  * transaction per direction. Even a partial AW/W pair holds the leaf awake.
  */
class RccPort(leaf: AxiLite4, running: Bool, released: Bool) extends Area {
  val bus = AxiLite4(PeripheralConfig.Axi4LiteCfg)
  val open = running && released
  leaf.ar << bus.ar.continueWhen(open)
  leaf.aw << bus.aw.continueWhen(open)
  leaf.w << bus.w.continueWhen(open)
  bus.r << leaf.r.continueWhen(open)
  bus.b << leaf.b.continueWhen(open)
  val reading, writing = RegInit(False)
  when(bus.r.fire) { reading := False }
  when(bus.b.fire) { writing := False }
  when(bus.ar.fire) { reading := True }
  when(bus.aw.fire || bus.w.fire) { writing := True }
  val access = reading || writing || bus.ar.valid || bus.aw.valid || bus.w.valid
}
