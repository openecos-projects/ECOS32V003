package CPU_TEST.peripheral.Touch

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

case class AxiLite4Touch() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val irq, busy, start = out Bool()
    val channel = out UInt(4 bits)
    val tag = out UInt(8 bits)
    val responseTag = in UInt(8 bits)
    val valid = in Bool()
    val sample = in Bits(16 bits)
  }

  val base = 0x40031000L
  val a = io.axi
  val haveAddr, haveData, bv, rv, bErr, rErr = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val wd, rd = Reg(Bits(32 bits))
  val lanes = Reg(Bits(4 bits))
  val live = !ClockDomain.current.isResetActive
  a.aw.ready := live && !haveAddr && !bv
  a.w.ready := live && !haveData && !bv
  a.ar.ready := live && !rv
  when(a.aw.fire) { haveAddr := True; addr := a.aw.addr }
  when(a.w.fire) { haveData := True; wd := a.w.data; lanes := a.w.strb }
  a.b.valid := bv
  a.b.resp := bErr ## False
  a.r.valid := rv
  a.r.data := rd
  a.r.resp := rErr ## False
  when(a.b.fire) { bv := False }
  when(a.r.fire) { rv := False }
  val commit = haveAddr && haveData
  when(commit) {
    haveAddr := False; haveData := False; bv := True; bErr := True
  }
  val byteMask = Cat((0 until 4).map(i => B(8 bits, default -> lanes(i))))
  val payload = wd & byteMask
  def writeAt(offset: Int): Bool = {
    val hit = commit && addr === base + offset
    when(hit) { bErr := False }
    hit
  }
  def config(offset: Int, width: Int, reset: Int = 0): Bits = {
    val reg = Reg(Bits(width bits)) init reset
    when(writeAt(offset)) { reg := (reg & ~byteMask.resize(width)) | payload.resize(width) }
    reg
  }
  val ctrl = writeAt(0) && lanes(0)
  val auto = RegInit(False)
  when(ctrl) { auto := wd(2) }
  val mask = config(4, 10)
  val period = config(8, 24, 100000)
  val timeout = config(12, 16, 1024)
  val threshold = config(16, 32, 0x80010)
  val debounce = config(20, 8, 1)
  val ien = config(48, 4)
  val press, release, error = Reg(Bits(10 bits)) init 0
  val done = RegInit(False)
  for ((offset, flags) <- Seq(32 -> press, 36 -> release, 40 -> error)) {
    when(writeAt(offset)) { flags := flags & ~payload(9 downto 0) }
  }
  when(writeAt(44) && payload(0)) { done := False }
  io.irq := (press.orR && ien(0)) || (release.orR && ien(1)) ||
    (error.orR && ien(2)) || (done && ien(3))

  val raw, baseline = Vec.fill(10)(Reg(Bits(16 bits)) init 0)
  val count = Vec.fill(10)(Reg(UInt(8 bits)) init 0)
  val calibrated, state, pending = Reg(Bits(10 bits)) init 0
  val calibrating, start = RegInit(False)
  val gap = Reg(UInt(24 bits)) init 0
  val left = Reg(UInt(16 bits)) init 0
  val busy = pending.orR
  val current = OHMasking.first(pending)
  val channel = OHToUInt(current)
  val remaining = pending & ~current
  io.busy := busy
  io.start := start
  io.channel := channel
  val tag = Reg(UInt(8 bits)) init 0
  io.tag := tag
  val received = io.valid && io.responseTag === tag

  // Keep the selected channel until response or deadline. The request cycle
  // itself is excluded from the response window.
  start := False
  when(!busy) {
    when(gap =/= 0) { gap := gap - 1 }
    when(!auto || (ctrl && !wd(2))) { gap := 0 }
    val manual = ctrl && wd(1 downto 0).orR
    val periodic = Mux(ctrl, wd(2), auto) && gap === 0
    when(mask.orR && (manual || periodic)) {
      pending := mask
      calibrating := ctrl && wd(1)
      start := True
    }
  } elsewhen(start) {
    left := timeout.asUInt
  } elsewhen(received || left <= 1) {
    tag := tag + 1
    pending := remaining
    start := remaining.orR
    when(!remaining.orR) {
      calibrating := False
      done := True
      gap := Mux(Mux(ctrl, wd(2), auto), period.asUInt, U(0, 24 bits))
    }
    val ref = baseline(channel).asUInt
    val delta = Mux(io.sample.asUInt >= ref, io.sample.asUInt - ref, U(0, 16 bits))
    val down = state(channel)
    val crossing = Mux(down, delta <= threshold(31 downto 16).asUInt,
      delta >= threshold(15 downto 0).asUInt)
    val nextCount = count(channel) + 1
    count(channel) := U(0, 8 bits)
    when(!received) {
      error(channel) := True
    } otherwise {
      raw(channel) := io.sample
      when(calibrating) {
        baseline(channel) := io.sample
        calibrated(channel) := True
        state(channel) := False
      } elsewhen(calibrated(channel) && crossing) {
        when(nextCount >= debounce.asUInt) {
          state(channel) := !down
          when(down) { release(channel) := True } otherwise { press(channel) := True }
        } otherwise { count(channel) := nextCount }
      }
    }
  } otherwise { left := left - 1 }

  val status = calibrated ## B(0, 8 bits) ## channel ## B(0, 2 bits) ## calibrating ## busy
  val registers = Seq(auto ## B(0, 2 bits), mask, period, timeout, threshold, debounce,
    status, state, press, release, error, done.asBits, ien)
  when(a.ar.fire) {
    rv := True; rErr := True; rd := 0
    for ((offset, bank) <- Seq(0 -> registers, 64 -> raw.toSeq, 128 -> baseline.toSeq);
         (reg, i) <- bank.zipWithIndex) {
      when(a.ar.addr === base + offset + 4*i) { rd := reg.resized; rErr := False }
    }
  }
}

object TouchGen extends App {
  for (mhz <- Seq(50, 80, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"Peripheral/Touch/test/target/$mhz").generateVerilog(AxiLite4Touch())
  }
}
