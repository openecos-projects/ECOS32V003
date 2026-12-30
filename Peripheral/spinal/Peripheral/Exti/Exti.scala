package CPU_TEST.peripheral.Exti

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

case class AxiLite4Exti() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val rise, fall = in Bits(40 bits)
    val irq, events = out Bits(16 bits)
    val wake = out Bool()
  }
  val base = 0x40013000L
  val imr, emr, rtsr, ftsr, pending = Reg(Bits(16 bits)) init 0
  val pin = Vec.tabulate(16)(i => Reg(UInt(6 bits)) init i)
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
  val aligned = addr(1 downto 0) === 0
  val control = addr >= base && addr <= base + 0x14
  val selector = addr >= base + 0x20 && addr < base + 0x60
  val known = aligned && (control || selector)
  val legal = known && lanes.andR && Mux(selector, data.asUInt < 40, !data(31 downto 16).orR)
  val write = commit && legal
  when(commit) {
    haveAddr := False; haveData := False; bValid := True
    bError := !(legal || (known && !lanes.orR))
  }
  val payload = data(15 downto 0)
  val controls = Seq(imr, emr, rtsr, ftsr)
  for ((reg, i) <- controls.zipWithIndex) {
    when(write && addr === base + 4*i) { reg := payload }
  }
  val hit = Bits(16 bits)
  val software = payload.andMask(write && addr === base + 0x10)
  val clear = payload.andMask(write && addr === base + 0x14)
  for (i <- 0 until 16) {
    when(write && addr === base + 0x20 + 4*i) { pin(i) := payload(5 downto 0).asUInt }
    hit(i) := software(i) || (rtsr(i) && io.rise.resize(64)(pin(i))) ||
                            (ftsr(i) && io.fall.resize(64)(pin(i)))
  }
  pending := (pending & ~clear) | hit
  io.irq := pending & imr
  io.events := RegNext(hit & emr) init 0
  io.wake := io.irq.orR || io.events.orR

  when(a.ar.fire) {
    rValid := True; readData := 0; rError := True
    for ((reg, i) <- (controls ++ Seq(B(0, 16 bits), pending)).zipWithIndex) {
      when(a.ar.addr === base + 4*i) { readData := reg.resized; rError := False }
    }
    for (i <- 0 until 16) {
      when(a.ar.addr === base + 0x20 + 4*i) { readData := pin(i).asBits.resized; rError := False }
    }
  }
}

object ExtiGen extends App {
  for (mhz <- Seq(50, 80, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"Peripheral/Exti/test/target/$mhz").generateVerilog(AxiLite4Exti())
  }
}
