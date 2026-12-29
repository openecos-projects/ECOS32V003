package CPU_TEST.peripheral.Crc

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

object CrcMap {
  val base = 0x4000c000L
}

/** CRC-32/ISO-HDLC and CRC-32/MPEG-2 share one MSB-first byte datapath. */
case class AxiLite4Crc(base: BigInt = CrcMap.base) extends Component {
  require(base >= 0 && base < (BigInt(1) << 32) && base % 4096 == 0)
  noIoPrefix()
  val io = new Bundle { val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg)) }
  val a = io.axi
  val seed = B(0xffffffffL, 32 bits)
  val state = Reg(Bits(32 bits)) init seed
  val mpeg = RegInit(False)
  val result = Mux(mpeg, state, ~state.reversed)

  // Unroll exactly eight polynomial steps. Reflection never changes byte order.
  def advance(crc: Bits, octet: Bits): Bits = {
    val input = Mux(mpeg, octet, octet.reversed)
    (7 to 0 by -1).foldLeft(crc) { (v, i) =>
      (v |<< 1) ^ Mux(v.msb ^ input(i), B(0x04c11db7L,32 bits), B(0,32 bits))
    }
  }

  val haveAddr, haveData, bv, be, rv, re = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, rd = Reg(Bits(32 bits))
  val lanes = Reg(Bits(4 bits))
  val live = !ClockDomain.current.isResetActive
  val process = haveAddr && haveData
  a.aw.ready := live && !haveAddr && !bv
  a.w.ready := live && !haveData && !bv
  when(a.aw.fire) { haveAddr := True; addr := a.aw.addr }
  when(a.w.fire) { haveData := True; data := a.w.data; lanes := a.w.strb }
  a.b.valid := bv
  a.b.resp := be ## False
  when(a.b.fire) { bv := False }

  // Inspect lanes in increasing address order. Even sparse masks append no padding.
  val dr = addr === base
  val ctrl = addr === base + 4
  val restart = ctrl && lanes.andR && data(31 downto 1) === 0
  when(process) {
    when(dr && lanes(0)) { state := advance(state, data(7 downto 0)) }
    when(restart) { state := seed; mpeg := data(0) }
    when(dr && lanes(3 downto 1).orR) {
      lanes := lanes |>> 1
      data := data |>> 8
    } otherwise {
      haveAddr := False; haveData := False; bv := True
      be := !(dr || restart || (ctrl && !lanes.orR))
    }
  }

  // No intermediate CRC is externally visible. A read accepted at the same
  // edge as the final input handshake precedes that write; B means committed.
  a.ar.ready := live && !rv && !process
  a.r.valid := rv
  a.r.data := rd
  a.r.resp := re ## False
  when(a.r.fire) { rv := False }
  when(a.ar.fire) {
    rv := True; rd := 0; re := False
    when(a.ar.addr === base) { rd := result }
      .elsewhen(a.ar.addr === base + 4) { rd := mpeg.asBits.resized }
      .otherwise { re := True }
  }
}

object CrcGen extends App {
  Sys.spinalConfig.generateVerilog(AxiLite4Crc())
}
