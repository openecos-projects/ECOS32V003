package CPU_TEST.peripheral.Flash

import CPU_TEST.peripheral.Common.{QspiDriver, QspiDriverCfg, QspiMaster, QspiMode}
import spinal.core._
import spinal.lib.fsm._

/** Read-only SPI NOR front end. A strapped ISP boot never selects this PHY. */
case class FlashDriver(pins: QspiMaster, enabled: Bool, timing: Option[Bits] = None) extends Area {
  private val initialized = timing.map(_ => RegInit(False))
  private val frame = timing.map(_ => Reg(Bits(9 bits)) init 1)
  private val phy = QspiDriver(pins, QspiDriverCfg(withDivider = timing.isDefined), frame.map(_(8)))
  // Track only while deselected, including the edge asserting CS. A stopped
  // prefetch may restart the PHY from idle with CS still low.
  timing.foreach { cfg =>
    val next = Mux(initialized.get, cfg, B(1, 9 bits))
    when(pins.csn) {
      frame.get := next
      phy.dr_cfg_div(next(7 downto 0).asUInt)
    }
  }
  private val changed = timing.map(_ =/= frame.get).getOrElse(False)
  private val hz = ClockDomain.current.frequency.getValue.toLong
  private val resetWait = ((hz * 30 + 999999) / 1000000).toInt
  private val gap = ((hz + 19999999) / 20000000).toInt
  private val remaining = Reg(UInt(log2Up(resetWait + 1) bits)) init 0
  private val request, accepted, active, consume = Bool()
  private val addr = UInt(24 bits)
  request := False; accepted := False; active := False; consume := False; addr := 0
  def dr_read_req(address: UInt): Unit = { request := True; addr := address.resized }
  def dr_read_accepted(): Bool = accepted
  def dr_read_active(): Bool = active
  def dr_read_valid(): Bool = active && phy.dr_wr_ready()
  def dr_read_data(): Bits = { consume := True; phy.dr_wr_rdata() }

  private val quad, crm = RegInit(False)
  private val failed = RegInit(False)
  def dr_failed(): Bool = failed
  private def serial(bits: Bits, clocks: Int): Unit = phy.dr_wr_req(bits, clocks, QspiMode.Spi, true)
  private def receive(): Unit = {
    when(quad) { phy.dr_wr_req(0,8,QspiMode.Qspi,false) }
      .otherwise { phy.dr_wr_req(0,32,QspiMode.Spi,false) }
  }
  private val fsm = new StateMachine {
    val ready, header, address, dummy, data, finish, pause = new State
    val init = new State with EntryPoint
    val stage = Reg(UInt(3 bits)) init 0
    // At least one second even at the maximum slot frequency (16 clocks/poll).
    val polls = Reg(UInt(log2Up(hz / 16 + 1) bits)) init 0
    val issued = RegInit(False)
    // A non-writing FF escape releases a possible continuous-read session
    // before reset. Leave SR1/SR2 and the block protection bits untouched.
    init.whenIsActive {
      when(remaining =/= 0) { remaining := remaining - 1 }
      .elsewhen(enabled && !issued && !failed) {
        phy.dr_io_cs(False)
        switch(stage) {
          is(0) { phy.dr_wr_req(B(0xffffffffL,32 bits),8,QspiMode.Qspi,true) }
          is(1) { serial(B(0xab,8 bits),8) } // release deep power-down
          is(2) { serial(B(0x0500,16 bits),16) } // never reset a busy NOR
          is(3) { serial(B(0x66,8 bits),8) }
          is(4) { serial(B(0x99,8 bits),8) }
          is(5) { serial(B(0x3500,16 bits),16) }
        }
        issued := True
      }.elsewhen(issued && phy.dr_wr_ready() && !phy.dr_wr_last_fall()) {
        phy.dr_io_cs(True); issued := False
        remaining := Mux(stage === 4, U(resetWait), Mux(stage === 1, U((hz / 200000).toInt), U(gap))).resized
        when(stage === 2 && phy.dr_wr_rdata()(0)) {
          polls := polls + 1
          when(polls.andR) { failed := True }
        }.elsewhen(stage === 5) {
          quad := phy.dr_wr_rdata()(1)
          initialized.foreach(_ := True)
          goto(pause)
        } otherwise { stage := stage + 1 }
      }
    }
    pause.whenIsActive {
      when(remaining === 0) { goto(ready) } otherwise { remaining := remaining - 1 }
    }
    def sendAddress(): Unit = {
      when(quad) { phy.dr_wr_req(addr.asBits ## B(0xa0,8 bits),8,QspiMode.Qspi,true) }
        .otherwise { serial(addr.asBits,24) }
      accepted := True
      goto(address)
    }
    ready.whenIsActive {
      when(request && enabled && phy.dr_wr_ready()) {
        phy.dr_io_cs(False)
        when(crm) { sendAddress() } otherwise {
          serial(Mux(quad,B(0xeb,8 bits),B(0x0b,8 bits)),8)
          goto(header)
        }
      }
    }
    header.whenIsActive { when(phy.dr_wr_ready()) { sendAddress() } }
    address.whenIsActive {
      when(phy.dr_wr_ready()) {
        when(quad) { phy.dr_wr_req(0,4,QspiMode.Qspi,false) }
          .otherwise { phy.dr_wr_req(0,8,QspiMode.Spi,false) }
        goto(dummy)
      }
    }
    dummy.whenIsActive { when(phy.dr_wr_ready()) { receive(); goto(data) } }
    def close(): Unit = {
      phy.dr_io_cs(True); crm := quad
      remaining := gap-1
      goto(pause)
    }
    data.whenIsActive {
      active := True
      when(phy.dr_wr_ready()) {
        when(request || changed) {
          when(phy.dr_wr_last_fall()) { goto(finish) } otherwise { close() }
        }.elsewhen(consume) { receive() }
      }
    }
    finish.whenIsActive { close() }
  }
}
