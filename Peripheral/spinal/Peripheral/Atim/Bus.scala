package CPU_TEST.peripheral.Atim

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Common.{Dio, TimerCascade}
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

case class AxiLite4Atim(base: BigInt, withCascade: Boolean = false) extends Component {
  require(base >= 0 && base < (BigInt(1) << 32) && base % 4096 == 0)
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val ch = Dio(4)
    val chN, chNOe = out Bits(3 bits)
    val etr, bkin = in Bool()
    val itr = in Bits(4 bits)
    val cascade = withCascade generate TimerCascade()
    val trgo, irqBreak, irqUpdate, irqTriggerCom, irqCC = out Bool()
    val dmaUpdate, dmaCom, dmaTrigger, outputsEnabled = out Bool()
    val dmaCapture, dmaOver = out Bits(4 bits)
  }
  val bus = new AtimBus(io.axi, base)
  val core = new AtimCore(this)
  io.dmaOver := RegNext(core.over) init 0
  io.outputsEnabled := core.bdtr(15)
}

/** One outstanding response in each direction. AW and W each have a holding slot. */
class AtimBus(a: AxiLite4, base: BigInt) extends Area {
  val words = Vec(Bits(32 bits), 21)
  val dcr = words(18)
  val index = Reg(UInt(5 bits)) init 0
  val last = dcr(12 downto 8).asUInt
  val first = dcr(4 downto 0).asUInt
  val sequenceOk = last <= 17 && (first +^ last) <= 17
  def advance(i: UInt) = Mux(i === last, U(0, 5 bits), i + 1)
  def legal(addr: UInt) = addr(31 downto 12) === (base >> 12) && addr(11 downto 0) <= 80 && addr(1 downto 0) === 0

  val rValid, bValid = RegInit(False)
  a.r.valid := rValid
  a.b.valid := bValid
  a.ar.ready := !rValid || a.r.ready
  val readPort = a.ar.addr(6 downto 2)
  val rIndirect = readPort === 19
  val rOk = legal(a.ar.addr) && (!rIndirect || sequenceOk)
  val rIndex = Mux(rIndirect, first + index, readPort)
  val read = a.ar.fire && rOk
  def reading(i: Int): Bool = read && rIndex === i
  when(a.r.fire) { rValid := False }
  when(a.ar.fire) { rValid := True }
  a.r.data := RegNextWhen(Mux(rOk, words(rIndex), B(0, 32 bits)), a.ar.fire) init 0
  a.r.resp := RegNextWhen(!rOk ## False, a.ar.fire) init 0
  val afterRead = Mux(read && rIndirect, advance(index), index)

  val haveAddr, haveData = RegInit(False)
  a.aw.ready := !haveAddr && (!bValid || a.b.ready)
  a.w.ready := !haveData && (!bValid || a.b.ready)
  val addr = Mux(haveAddr, RegNextWhen(a.aw.addr, a.aw.fire), a.aw.addr)
  val data = Mux(haveData, RegNextWhen(a.w.data, a.w.fire), a.w.data)
  val strb = Mux(haveData, RegNextWhen(a.w.strb, a.w.fire), a.w.strb)
  val commit = (haveAddr || a.aw.fire) && (haveData || a.w.fire)
  val port = addr(6 downto 2)
  val indirect = port === 19
  val ok = legal(addr) && (!indirect || sequenceOk)
  val wIndex = Mux(indirect, first + afterRead, port)
  val write = commit && ok
  val mask = Cat((0 until 4).map(i => B(8 bits, default -> strb(i))))
  def writing(i: Int): Bool = write && wIndex === i
  def merge(i: Int, old: Bits): Bits = {
    val m = mask.resize(old.getWidth)
    Mux(writing(i), (old & ~m) | (data.resize(old.getWidth) & m), old)
  }
  when(a.aw.fire) { haveAddr := True }
  when(a.w.fire) { haveData := True }
  when(a.b.fire) { bValid := False }
  when(commit) { haveAddr := False; haveData := False; bValid := True }
  a.b.resp := RegNextWhen(!ok ## False, commit) init 0
  index := afterRead
  // A no-op access (including a strobe on reserved bytes only) cannot consume an item.
  val wide = wIndex === 9 || wIndex === 11 || (wIndex >= 13 && wIndex <= 16)
  val byteOnly = wIndex === 5 || wIndex === 12
  val selected = Mux(wide, strb.orR, Mux(byteOnly, strb(0), Mux(wIndex === 17, strb(1), strb(1 downto 0).orR)))
  when(write && indirect && selected) {
    index := advance(afterRead)
  }
  when(writing(18) && strb(1 downto 0).orR) { index := 0 }
}

object AtimRegression extends App {
  for (mhz <- Seq(50, 80, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"target/atim/$mhz").generateVerilog(AxiLite4Atim(0))
  }
}

object AtimGen extends App {
  Sys.spinalConfig.generateVerilog(AxiLite4Atim(0))
}
