package CPU_TEST.Soc

import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi.Axi4

case class EcosBootRom() extends BlackBox {
  setBlackBoxName("ics55_ecos_rom_1024x32_m8_b1")
  noIoPrefix()
  val io = new Bundle {
    val CLK, CEB, MARE = in Bool()
    val MAR = in Bits(4 bits)
    val A = in UInt(10 bits)
    val Q = out Bits(32 bits)
  }
  mapClockDomain(clock = io.CLK)
}

/** CPU-only synchronous read port. Preserve ROM output while R is stalled. */
case class BootRom(image: Option[Seq[BigInt]] = None) extends Component {
  noIoPrefix()
  val io = new Bundle { val axi = slave(Axi4(SystemMap.initiator)) }
  val a = io.axi
  val valid, error = RegInit(False)
  val left = Reg(UInt(8 bits)) init 0
  val live = !ClockDomain.current.isResetActive
  val bad = a.ar.len =/= 0 || a.ar.size > 2 || a.ar.burst(1)
  a.ar.ready := live && !valid
  val read = a.ar.fire && !bad
  val word = a.ar.addr(11 downto 2)
  val payload = image match {
    case None =>
      val rom = EcosBootRom()
      rom.io.CEB := !read
      rom.io.MARE := False
      rom.io.MAR := 0
      rom.io.A := word
      rom.io.Q
    case Some(words) =>
      require(words.nonEmpty && words.size <= 1024 && words.forall(w => w >= 0 && w.bitLength <= 32))
      val decoded = Bits(32 bits)
      decoded := 0
      for ((value, index) <- words.zipWithIndex if value != 0) {
        when(word === index) { decoded := B(value,32 bits) }
      }
      RegNextWhen(decoded, read)
  }
  when(a.ar.fire) { valid := True; error := bad; left := a.ar.len }
  a.r.valid := valid
  a.r.data := Mux(error, B(0,32 bits), payload)
  a.r.last := left === 0
  a.r.resp := error ## False
  when(a.r.fire) {
    when(left === 0) { valid := False } otherwise { left := left - 1 }
  }
  val drain, response = RegInit(False)
  a.aw.ready := live && !drain && !response
  a.w.ready := drain
  when(a.aw.fire) { drain := True }
  when(a.w.fire && a.w.last) { drain := False; response := True }
  a.b.valid := response
  a.b.resp := B"10"
  when(a.b.fire) { response := False }
}
