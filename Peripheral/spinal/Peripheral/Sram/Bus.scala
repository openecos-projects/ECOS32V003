package CPU_TEST.peripheral.Sram

import CPU_TEST.BlackBox.EcosSram512x32
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.misc.SizeMapping

/** One synchronous macro access per cycle, one response slot per direction. */
case class AxiSram(mapping: SizeMapping) extends Component {
  require(mapping.size == 512 * 4 && mapping.base % mapping.size == 0)
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(PeripheralConfig.Axi4Cfg))
  }
  val ar = io.axi.ar.unburstify
  val aw = io.axi.aw.unburstify
  val w = io.axi.w
  val r = io.axi.r
  val b = io.axi.b

  // Only paired AW/W beats compete for the port. A stalled response must not
  // prevent progress in the other direction.
  val readFree = !r.valid || r.ready
  val writeFree = !b.valid || b.ready
  val writeTurn = RegInit(False)
  ar.ready := readFree && !(aw.valid && w.valid && writeFree && writeTurn)
  val grantWrite = writeFree && !(ar.valid && readFree && !writeTurn)
  aw.ready := grantWrite && w.valid
  w.ready := grantWrite && aw.valid
  when(ar.fire || w.fire) { writeTurn := ar.fire }

  // Check each beat before truncation: a burst can cross the 2 KiB boundary.
  val readHit = mapping.hit(ar.addr)
  val writeHit = mapping.hit(aw.addr)
  val write = w.fire && writeHit && w.strb.orR
  val word = Mux(write, aw.addr(10 downto 2), ar.addr(10 downto 2))
  val ram = EcosSram512x32()
  val q = ram.access((ar.fire && readHit) || write, write, word, w.data, w.strb)

  // Q is already synchronous. The macro is write-through, so save the first
  // stalled response before a concurrent write can change Q.
  r.valid := RegNext(ar.fire || r.isStall) init False
  r.id := RegNextWhen(ar.id, ar.fire)
  r.last := RegNextWhen(ar.last, ar.fire)
  val mapped = RegNextWhen(readHit, ar.fire)
  val held = RegNext(r.isStall) init False
  val snapshot = RegNextWhen(q, r.isStall && !held)
  r.data := Mux(mapped, Mux(held, snapshot, q), B(0, 32 bits))
  r.setOKAY()
  when(!mapped) { r.setDECERR() }

  // One B per burst, retaining any address error until the response is taken.
  val error = RegInit(False)
  when(b.fire) { error := False }
  when(w.fire && !writeHit) { error := True }
  b.valid := RegNext((w.fire && aw.last) || b.isStall) init False
  b.id := RegNextWhen(aw.id, w.fire && aw.last)
  b.setOKAY()
  when(error) { b.setDECERR() }
}
