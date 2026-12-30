package CPU_TEST.Soc

import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

/** Four 8-source groups upstream of the unchanged Darch PLIC. Synchronous inputs. */
case class IrqGroups() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val sources = in Bits(32 bits)
    val irq = out Bits(4 bits)
  }
  val a = io.axi
  val enable, pending = Reg(Bits(32 bits)) init 0
  val aw = a.aw.stage()
  val w = a.w.stage()
  val bv, rv = RegInit(False)
  aw.ready := w.valid && !bv
  w.ready := aw.valid && !bv
  val base = Resources.irqGroup
  val mask = Cat((0 until 4).map(i => B(8 bits, default -> w.strb(i))))
  val selected = w.data & mask
  def write(off: Int) = aw.fire && aw.addr === base+off
  when(write(0)) { enable := (enable & ~mask) | selected }
  val clear = selected.andMask(write(4))
  val software = selected.andMask(write(8))
  pending := (pending & ~clear) | ((io.sources | software) & enable)
  for(i <- 0 until 4) io.irq(i) := (pending & enable)(8*i,8 bits).orR
  a.b.valid := bv
  a.b.resp := RegNextWhen(!(write(0) || write(4) || write(8)) ## False, aw.fire) init 0
  when(a.b.fire) { bv := False }
  when(aw.fire) { bv := True }
  a.ar.ready := !rv
  a.r.valid := rv
  val data = Reg(Bits(32 bits)) init 0
  val error = RegInit(False)
  a.r.data := data
  a.r.resp := error ## False
  when(a.r.fire) { rv := False }
  when(a.ar.fire) {
    rv := True; data := 0; error := False
    switch(a.ar.addr) {
      is(base) { data := enable }
      is(base+4) { data := pending }
      is(base+8) { data := 0 }
      is(base+12) { data := io.sources }
      is(base+16) { data := (pending & enable) }
      default { error := True }
    }
  }
}
