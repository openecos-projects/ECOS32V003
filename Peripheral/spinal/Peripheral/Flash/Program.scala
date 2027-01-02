package CPU_TEST.peripheral.Flash

import CPU_TEST.peripheral.Common.{QspiDriver, QspiDriverCfg, QspiMaster, QspiMode}
import spinal.core._
import spinal.lib.bus.amba4.axilite.AxiLite4

object FlashProgram {
  val base = 0x4000e000L
  val key = 0x46534c48L
}

/** ROM-boot-only, single outstanding SPI NOR command. No implicit status writes. */
case class FlashProgram(a: AxiLite4, pins: QspiMaster, enabled: Bool, timing: Option[Bits] = None) extends Area {
  import FlashProgram._
  val phy = QspiDriver(pins, QspiDriverCfg(withDivider = true))
  val hz = ClockDomain.current.frequency.getValue.toLong
  val divider = ((hz + 49999999) / 50000000 - 1).toInt
  phy.dr_cfg_div(U(divider,8 bits))
  val gapCycles = ((hz + 9999999) / 10000000).toInt
  val busy, done, unlocked = RegInit(False)
  val error = Reg(UInt(3 bits)) init 0
  val offset = Reg(UInt(24 bits)) init 0
  val length = Reg(UInt(9 bits)) init 0
  val result = Reg(Bits(32 bits)) init 0
  val page = Mem(Bits(32 bits),64)
  val filled = Reg(UInt(7 bits)) init 0
  val words = (length + 3)(8 downto 2)
  val inPage = offset(7 downto 0).resize(10) + length.resize(10) <= 256
  val aw, w, bv, be, rv, re = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, rd = Reg(Bits(32 bits))
  val mask = Reg(Bits(4 bits))
  val live = !ClockDomain.current.isResetActive
  a.aw.ready := live && !aw && !bv
  a.w.ready := live && !w && !bv
  a.ar.ready := live && !rv
  when(a.aw.fire) { aw := True; addr := a.aw.addr }
  when(a.w.fire) { w := True; data := a.w.data; mask := a.w.strb }
  a.b.valid := bv; a.b.resp := be ## False
  a.r.valid := rv; a.r.data := rd; a.r.resp := re ## False
  when(a.b.fire) { bv := False }
  when(a.r.fire) { rv := False }
  when(a.ar.fire) {
    rv := True; re := False; rd := 0
    switch(a.ar.addr) {
      is(base) { rd := (enabled ## unlocked ## error ## done ## busy).resized }
      is(base+4) { rd := offset.asBits.resized }
      is(base+8) { rd := length.asBits.resized }
      is(base+12) { rd := filled.asBits.resized }
      is(base+16) { rd := result }
      timing.foreach { cfg => is(base+32) { rd := cfg.resized } }
      default { re := True }
    }
  }
  val op = data(7 downto 0)
  val identify = op === 0x9f || op === 0x35 || op === 0x05 || op === 0xff
  val read = (op === 3 || op === 0x5a) && offset <= 0xfffffc
  val erase = op === 0x20 && offset(11 downto 0) === 0
  val program = op === 2 && length =/= 0 && filled === words && inPage
  val allowed = data(31 downto 8) === 0 && (identify || op === 0xab || read || (unlocked && (erase || program)))
  val write = aw && w && enabled && !busy && mask.andR
  val start = write && addr === base+20 && allowed
  val load = write && addr === base+12 && filled < words
  when(load) { page.write(filled.resize(6),data); filled := filled+1 }
  when(aw && w) {
    aw := False; w := False; bv := True; be := True
    when(!busy) { unlocked := False }
    timing.foreach { cfg =>
      when(!enabled && addr === base+32 && mask.andR && !data(31 downto 9).orR) {
        cfg := data(8 downto 0); be := False
      }
    }
    when(write) {
      when(addr === base && data === key) { unlocked := True; be := False }
      when(addr === base+4 && !data(31 downto 24).orR) { offset := data(23 downto 0).asUInt; filled := 0; be := False }
      when(addr === base+8 && data.asUInt <= 256) { length := data(8 downto 0).asUInt; filled := 0; be := False }
      when(load || start) { be := False }
    }
  }

  object Phase extends SpinalEnum { val idle, issue, waitHeader, dummy, push, waitData, closeFrame, gap = newElement() }
  import Phase._
  val phase = Reg(Phase()) init idle
  val command, opcode = Reg(Bits(8 bits)) init 0
  val index = Reg(UInt(6 bits)) init 0
  val left = Reg(UInt(9 bits)) init 0
  val gapCount = Reg(UInt(log2Up(gapCycles+1) bits)) init 0
  val deadline = Reg(UInt(log2Up(hz+1) bits)) init 0
  val checkWel = RegInit(False)
  val word = page.readAsync(index)
  val rx = phy.dr_wr_rdata()
  def reverseBytes(x: Bits): Bits = x(7 downto 0) ## x(15 downto 8) ## x(23 downto 16) ## x(31 downto 24)
  def send(x: Bits, clocks: UInt): Unit = phy.dr_wr_req(x,clocks,QspiMode.Spi,true)
  def finish(code: Int): Unit = {
    error := code; done := True; busy := False; phase := idle
  }
  when(busy && deadline =/= 0) { deadline := deadline - 1 }
  switch(phase) {
    is(idle) {
      when(start) {
        busy := True; done := False; error := 0; result := 0
        index := 0; left := length; command := op; checkWel := False
        opcode := Mux(erase || program,B(6,8 bits),op)
        when(program) { filled := 0 }
        deadline := hz; phase := issue
      }
    }
    is(issue) {
      phy.dr_io_cs(False)
      when(opcode === 0xff) {
        // Explicit all-ones CRM escape. No command is sent on ISP entry.
        phy.dr_wr_req(B(0xffffffffL,32 bits),8,QspiMode.Qspi,true)
      }.elsewhen(opcode === 2 || opcode === 3 || opcode === 0x5a || opcode === 0x20) {
        send(opcode ## offset,32)
      } otherwise { send(opcode,8) }
      phase := waitHeader
    }
    is(waitHeader) {
      when(phy.dr_wr_ready()) {
        when(opcode === 6 || opcode === 0x20 || opcode === 0xff || opcode === 0xab) { phase := closeFrame }
        .elsewhen(opcode === 0x5a) { send(B(0,8 bits),8); phase := dummy }
        .elsewhen(opcode === 2) { phase := push }
        .otherwise {
          send(B(0,32 bits), Mux(opcode === 3,U(32,8 bits),Mux(opcode === 0x9f,U(24,8 bits),U(8,8 bits))))
          phase := waitData
        }
      }
    }
    is(dummy) {
      when(phy.dr_wr_ready()) { send(B(0,32 bits),32); phase := waitData }
    }
    is(push) {
      // PHY right-aligns variable length segments. Serialize lane 0 first.
      val payload = reverseBytes(word)
      when(left >= 4) { send(payload,32) }
      .elsewhen(left === 3) { send(payload(31 downto 8),24) }
      .elsewhen(left === 2) { send(payload(31 downto 16),16) }
      .otherwise { send(payload(31 downto 24),8) }
      phase := waitData
    }
    is(waitData) {
      when(phy.dr_wr_ready()) {
        when(opcode === 2 && left > 4) {
          left := left - 4; index := index+1; phase := push
        } otherwise { phase := closeFrame }
      }
    }
    is(closeFrame) {
      phy.dr_io_cs(True)
      gapCount := gapCycles-1; phase := gap
    }
    is(gap) {
      when(gapCount =/= 0) { gapCount := gapCount-1 }
      .elsewhen(opcode === 6) { checkWel := True; opcode := 5; phase := issue }
      .elsewhen(opcode === 2 || opcode === 0x20) { checkWel := False; opcode := 5; phase := issue }
      .elsewhen(opcode === 5 && command =/= 5) {
        result := rx(7 downto 0).resize(32)
        when(checkWel) {
          when(!rx(1) || rx(0)) { finish(1) } otherwise { opcode := command; phase := issue }
        }.elsewhen(!rx(0)) { finish(0) }
        .elsewhen(deadline === 0) { finish(2) }
        .otherwise { phase := issue }
      }.otherwise {
        result := Mux(opcode === 3 || opcode === 0x5a,reverseBytes(rx),rx)
        finish(0)
      }
    }
  }
}
