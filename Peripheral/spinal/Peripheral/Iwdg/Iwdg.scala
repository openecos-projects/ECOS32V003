package CPU_TEST.peripheral.Iwdg

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

object IwdgMap {
  val base = 0x4000b000L
  val unlock = 0x5555
  val start = 0xcccc
  val feed = 0xaaaa
}

case class AxiLite4Iwdg(externalLsi: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val lsi = externalLsi generate (in Bool())
    val coldResetn = in Bool()
    val trip, active = out Bool()
  }
  val sys = ClockDomain.current
  def coldDomain(clk: Bool) = {
    val raw = ClockDomain(clk, reset = io.coldResetn,
      config = ClockDomainConfig(resetKind = ASYNC, resetActiveLevel = LOW))
    val released = raw(BufferCC(True, init = False))
    raw.copy(reset = released)
  }
  // Both ends of the toggle handshake survive warm reset, including an in-flight command.
  val retained = new ClockingArea(coldDomain(sys.readClockWire)) {
    val request, starting = RegInit(False)
    val scale = Reg(UInt(3 bits)) init 0
    val reload = Reg(UInt(12 bits)) init 4095
  }
  retained.clockDomain.setSynchronousWith(sys)
  // MPC has a single legal clock. Use an enable, never a fabric-generated clock.
  val slow = new ClockingArea(if (externalLsi) coldDomain(io.lsi) else retained.clockDomain) {
    val advance = if (externalLsi) True else {
      val hz = sys.frequency.getValue.toLong
      require(hz % 40000 == 0 && hz >= 80000)
      val divider = Counter((hz / 40000).toInt)
      divider.increment()
      divider.willOverflowIfInc
    }
    val request = BufferCC(retained.request, init = False)
    val ack, running, pulse = RegInit(False)
    val phase = Reg(UInt(8 bits)) init 0
    val count = Reg(UInt(12 bits)) init 0
    val scale = Reg(UInt(3 bits)) init 0
    val tick = (0 to 6).map(i => (scale === i) && phase(i + 1 downto 0).andR).reduce(_ || _)
    val starting = Bool().addTag(crossClockDomain)
    starting := retained.starting
    count.addTag(crossClockDomain)
    scale.addTag(crossClockDomain)
    pulse := False
    when(advance) { ack := request }
    // Evaluate refresh before expiry so even the asynchronous trip path sees one decision.
    // Bundled data stays frozen until the synchronized acknowledgement returns.
    when(advance && request =/= ack && (starting =/= running)) {
      running := True
      phase := 0
      count := retained.reload
      scale := retained.scale
    } elsewhen(advance && running) {
      phase := phase + 1
      when(tick) {
        phase := 0
        when(count === 0) { running := False; pulse := True }
          .otherwise { count := count - 1 }
      }
    }
  }
  io.trip := slow.pulse
  io.active := slow.running
  val feedback = new ClockingArea(retained.clockDomain) {
    val busy = retained.request =/= BufferCC(slow.ack, init = False)
    val active = BufferCC(slow.running, init = False)
  }

  val a = io.axi
  val unlocked, aw, w, bv, be, rv, re = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val data, rd = Reg(Bits(32 bits))
  val mask = Reg(Bits(4 bits))
  val live = !sys.isResetActive && !retained.clockDomain.isResetActive
  a.aw.ready := live && !aw && !bv
  a.w.ready := live && !w && !bv
  a.ar.ready := live && !rv
  a.b.valid := live && bv
  a.b.resp := be ## False
  a.r.valid := live && rv
  a.r.resp := re ## False
  a.r.data := rd
  when(a.aw.fire) { aw := True; addr := a.aw.addr }
  when(a.w.fire) { w := True; data := a.w.data; mask := a.w.strb }
  when(a.b.fire) { bv := False }
  when(a.r.fire) { rv := False }
  def mapped(x: UInt) = x(31 downto 4) === (IwdgMap.base >> 4) && x(1 downto 0) === 0
  val commit = live && aw && w && !feedback.busy
  // A lost independent reference must not strand an accepted AXI write.
  // Preserve the first command until acknowledgement, reject only the waiter.
  if (externalLsi) {
    val limit = (sys.frequency.getValue.toLong / 1000).toInt
    val waited = Reg(UInt(log2Up(limit) bits)) init 0
    when(live && aw && w && feedback.busy) {
      when(waited === limit-1) {
        waited := 0; aw := False; w := False; bv := True; be := True
      } otherwise { waited := waited + 1 }
    } otherwise { waited := 0 }
  }
  val index = addr(3 downto 2)
  val key = index === 0 && (data === 0 || data === IwdgMap.unlock ||
    data === IwdgMap.start || data === IwdgMap.feed)
  val pr = unlocked && index === 1 && data.asUInt <= 6
  val rlr = unlocked && index === 2 && data(31 downto 12) === 0
  val valid = mapped(addr) && mask.andR && (key || pr || rlr)
  when(commit) {
    aw := False; w := False; bv := True
    be := !(valid || (mapped(addr) && !mask.orR))
    when(valid && key) { unlocked := data === IwdgMap.unlock }
  }
  // Cold reset may be asserted while sys is stopped. Its synchronized release
  // keeps live low for the first sys edges, discarding any old AXI transaction.
  when(!live) {
    aw := False; w := False; bv := False; rv := False; unlocked := False
  }
  val post = new ClockingArea(retained.clockDomain) {
    when(commit && valid) {
      when(pr) { retained.scale := data(2 downto 0).asUInt }
      when(rlr) { retained.reload := data(11 downto 0).asUInt }
      when(key && (data === IwdgMap.start || data === IwdgMap.feed)) {
        retained.starting := data === IwdgMap.start
        retained.request := !retained.request
      }
    }
  }
  when(a.ar.fire) {
    rv := True; re := !mapped(a.ar.addr); rd := 0
    when(mapped(a.ar.addr)) {
      switch(a.ar.addr(3 downto 2)) {
        is(1) { rd := retained.scale.asBits.resized }
        is(2) { rd := retained.reload.asBits.resized }
        is(3) { rd := B(0, 29 bits) ## unlocked ## feedback.active ## feedback.busy }
      }
    }
  }
}

object IwdgGen extends App {
  for (mhz <- Seq(50,80,100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency=FixedFrequency(mhz MHz),
      targetDirectory=s"Peripheral/Iwdg/test/target/$mhz").generateVerilog(AxiLite4Iwdg())
  }
}
