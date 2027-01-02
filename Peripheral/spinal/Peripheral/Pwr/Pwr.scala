package CPU_TEST.peripheral.Pwr

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

case class AxiLite4Pwr() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val wakeSources = in Bits(8 bits)
    val cpuIdle, dmaBusy, serialBusy, outputsEnabled, pvdLow, powerGood = in Bool()
    val dbp, backupReset, wake, irq, sleepGrant, stopGrant, standbyGrant = out Bool()
  }

  val base = 0x40016000L
  val cr = Reg(Bits(2 bits)) init 0
  val enable = Reg(Bits(8 bits)) init 0xff
  val request = Reg(Bits(3 bits)) init 0
  val cause = Reg(Bits(10 bits)) init 0
  val low = BufferCC(io.pvdLow, init = False, bufferDepth = 2)
  val good = BufferCC(io.powerGood, init = False, bufferDepth = 2)
  val sampled = RegNext(RegNext(True) init False) init False

  // Independent AW/W slots. Commit once, irrespective of B backpressure.
  val a = io.axi
  val haveAddr, haveData, bValid, rValid, bError, rError = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, readData = Reg(Bits(32 bits))
  val lanes = Reg(Bits(4 bits))
  val live = !ClockDomain.current.isResetActive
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
  val registers = Seq(cr, enable, request, cause)
  val offsets = Seq(0, 4, 8, 16)
  val known = (offsets :+ 20).map(o => addr === base + o).reduce(_ || _)
  val validMode = data === 0 || data === 1 || data === 2 || data === 4
  val legal = lanes.andR && ((addr === base && !data(31 downto 2).orR) ||
    (addr === base + 4 && !data(31 downto 8).orR) || (addr === base + 8 && validMode) ||
    (addr === base + 16 && !data(31 downto 10).orR) ||
    (addr === base + 20 && cr(0) && data === B(0xbacc0001L, 32 bits)))
  when(commit) {
    haveAddr := False; haveData := False; bValid := True
    bError := !(legal || (known && !lanes.orR))
  }
  def write(offset: Int): Bool = commit && legal && addr === base + offset
  when(write(0)) { cr := data.resized }
  when(write(4)) { enable := data.resized }
  when(write(8)) { request := data.resized }
  io.dbp := cr(0)
  io.backupReset := RegNext(write(20)) init False

  // Ignore the synchronizer's initial zero for power-failure logging only.
  val hits = (sampled && !good) ## low ## (enable & io.wakeSources)
  cause := (cause & ~data(9 downto 0).andMask(write(16))) | hits
  io.wake := cause.orR || hits.orR
  io.irq := cr(1) && cause(8)
  when(io.wake) { request := 0 }

  val busBusy = a.aw.valid || a.w.valid || a.ar.valid || haveAddr || haveData || bValid || rValid
  val safe = live && sampled && good && !io.wake && io.cpuIdle && !busBusy && !io.backupReset
  val deepSafe = safe && !io.dmaBusy && !io.serialBusy && !io.outputsEnabled
  io.sleepGrant := safe && request(0)
  io.stopGrant := deepSafe && request(1)
  io.standbyGrant := deepSafe && request(2)

  // AR itself inhibits grants. Report the last sampled grant before the access.
  val lastGrant = RegNext(io.standbyGrant ## io.stopGrant ## io.sleepGrant) init 0
  val status = io.wake ## lastGrant ##
    io.outputsEnabled ## io.serialBusy ## io.dmaBusy ## io.cpuIdle ## good ## low ## cause(8) ## cause.orR
  when(a.ar.fire) {
    rValid := True; readData := 0; rError := True
    for ((reg, offset) <- (registers.zip(offsets) ++ Seq(status -> 12, B(0, 32 bits) -> 20))) {
      when(a.ar.addr === base + offset) { readData := reg.resized; rError := False }
    }
  }
}

object PwrGen extends App {
  for (mhz <- Seq(50, 80, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"Peripheral/Pwr/test/target/$mhz").generateVerilog(AxiLite4Pwr())
  }
}
