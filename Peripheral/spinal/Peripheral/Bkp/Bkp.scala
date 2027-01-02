package CPU_TEST.peripheral.Bkp

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

case class AxiLite4Bkp() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val coldResetn, dbp, backupReset, tamper, second, alarm, calClock = in Bool()
    val irq, tamperFlag, rtcOut, rtcOe = out Bool()
  }
  val base = 0x40015000L
  val sys = ClockDomain.current
  val raw = ClockDomain(sys.readClockWire, reset = io.coldResetn,
    config = ClockDomainConfig(resetKind = ASYNC, resetActiveLevel = LOW))
  val released = raw(BufferCC(True, init = False))
  val cold = raw.copy(reset = released)
  cold.setSynchronousWith(sys)

  // The bus can reset independently of the retained registers.
  val a = io.axi
  val haveAddr, haveData, bValid, rValid, bError, rError = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, readData = Reg(Bits(32 bits))
  val lanes = Reg(Bits(4 bits))
  val live = !sys.isResetActive && released
  a.aw.ready := live && !haveAddr && !bValid
  a.w.ready := live && !haveData && !bValid
  a.ar.ready := live && !rValid
  when(a.aw.fire) { haveAddr := True; addr := a.aw.addr }
  when(a.w.fire) { haveData := True; data := a.w.data; lanes := a.w.strb }
  a.b.valid := bValid
  a.b.resp := bError ## False
  a.r.valid := rValid
  a.r.data := readData
  a.r.resp := rError ## False
  when(a.b.fire) { bValid := False }
  when(a.r.fire) { rValid := False }
  val commit = haveAddr && haveData
  val known = addr >= base + 4 && addr <= base + 0x34 && addr(1 downto 0) === 0
  when(commit) {
    haveAddr := False; haveData := False; bValid := True; bError := !known
  }
  val write = commit && known && io.dbp && live
  val mask = B(8 bits, default -> lanes(1)) ## B(8 bits, default -> lanes(0))
  val payload = data(15 downto 0) & mask

  val bank = new ClockingArea(cold) {
    val dr = Vec.fill(10)(Reg(Bits(16 bits)) init 0)
    val rtccr = Reg(Bits(10 bits)) init 0
    val cr = Reg(Bits(2 bits)) init 0
    val tpie, tef, tif = RegInit(False)
    val pin = BufferCC(io.tamper, init = False)
    val active = cr(0) && (pin ^ cr(1))
    val event = active && !(RegNext(active) init False)
    val csrWrite = write && addr === base + 0x34 && lanes(0)
    when(io.backupReset) {
      rtccr := 0; cr := 0; tpie := False; tef := False; tif := False
    } otherwise {
      when(write && addr === base + 0x2c) {
        rtccr := (rtccr & ~mask(9 downto 0)) | payload(9 downto 0)
      }
      when(write && addr === base + 0x30 && lanes(0)) { cr := payload(1 downto 0) }
      when(csrWrite) {
        tpie := payload(2)
        when(payload(0)) { tef := False }
        when(payload(1)) { tif := False }
      }
      when(active) { tef := True }
      when(event && tpie) { tif := True }
    }
    for (i <- 0 until 10) {
      when(io.backupReset || active) { dr(i) := 0 }
        .elsewhen(write && !tef && addr === base + 4*(i+1)) { dr(i) := (dr(i) & ~mask) | payload }
    }
    val csr = tif ## tef ## B(0, 5 bits) ## tpie ## B(0, 2 bits)
    io.tamperFlag := tef
    io.irq := tif && tpie
    io.rtcOe := !cr(0) && (rtccr(7) || rtccr(8))
    io.rtcOut := io.rtcOe && Mux(rtccr(7), io.calClock, Mux(rtccr(9), io.second, io.alarm))
  }
  when(a.ar.fire) {
    rValid := True; rError := True; readData := 0
    val registers = bank.dr.toSeq ++ Seq(bank.rtccr, bank.cr, bank.csr)
    for ((reg, i) <- registers.zipWithIndex) {
      when(a.ar.addr === base + 4*(i+1)) { readData := reg.resized; rError := False }
    }
  }
}

object BkpGen extends App {
  for (mhz <- Seq(50, 80, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"Peripheral/Bkp/test/target/$mhz").generateVerilog(AxiLite4Bkp())
  }
}
