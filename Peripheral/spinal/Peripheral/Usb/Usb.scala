package CPU_TEST.peripheral.Usb

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

case class AxiLite4Usb() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val irq, busy, txValid = out Bool()
    val txData = out Bits(8 bits)
    val txReady, rxActive, rxValid, rxError, busReset = in Bool()
    val rxData = in Bits(8 bits)
  }
  val base = 0x40032000L
  val ctrl = Reg(Bits(5 bits)) init 0
  val enabled = ctrl(0)
  val host = ctrl(1)
  val target = Reg(Bits(12 bits)) init 0
  val txLen, rxLen = Reg(UInt(7 bits)) init 0
  val op = Reg(UInt(2 bits)) init 0
  val outArm, inArm, outOne, inOne = RegInit(False)
  val limit, timer = Reg(UInt(24 bits)) init 0
  val events = Reg(Bits(11 bits)) init 0
  val raise, clear = Bits(11 bits)
  raise := 0
  clear := 0
  events := (events & ~clear) | raise
  io.irq := ctrl(2) && events.orR
  val tx = Vec.fill(16)(Reg(Bits(32 bits)))
  // Write into the unpublished bank until CRC, toggle and ACK all succeed.
  val rx = Vec.fill(128)(Reg(Bits(8 bits)))
  val published = RegInit(False)
  object Phase extends SpinalEnum {
    val idle, token, gap, data, waitData, waitAck, reply = newElement()
  }
  import Phase._
  val phase = RegInit(idle)
  val receiving = RegInit(False)
  val listening = phase === waitData || phase === waitAck || (phase === idle && !host)
  val active = enabled && !io.busReset
  io.busy := active && (phase =/= idle || receiving || (!host && io.rxActive))

  // Independent AW and W capture. Reads and responses stay stable under stalls.
  val a = io.axi
  val aw, w, bv, rv, be, re = RegInit(False)
  val addr = Reg(UInt(32 bits))
  val wd, rd = Reg(Bits(32 bits))
  val lanes = Reg(Bits(4 bits))
  val live = !ClockDomain.current.isResetActive
  a.aw.ready := live && !aw && !bv
  a.w.ready := live && !w && !bv
  a.ar.ready := live && !rv
  when(a.aw.fire) { aw := True; addr := a.aw.addr }
  when(a.w.fire) { w := True; wd := a.w.data; lanes := a.w.strb }
  a.b.valid := bv; a.b.resp := be ## False
  a.r.valid := rv; a.r.resp := re ## False; a.r.data := rd
  when(a.b.fire) { bv := False }
  when(a.r.fire) { rv := False }
  val status = op.asBits ## False ## rxLen.asBits ## B(0,3 bits) ## inOne ## outOne ## inArm ## outArm ## io.busy
  when(a.ar.fire) {
    rv := True; re := False; rd := 0
    switch(a.ar.addr) {
      is(base) { rd := ctrl.resized }
      is(base+4) { rd := target.resized }
      is(base+8) { rd := txLen.asBits.resized }
      is(base+12) { rd := 0 }
      is(base+16) { rd := status.resized }
      is(base+20) { rd := events.resized }
      is(base+24) { rd := limit.asBits.resized }
      is(base+28) { rd := (inOne ## outOne).resized }
      for (i <- 0 until 16) {
        is(base+64+i*4) { rd := tx(i) }
        is(base+128+i*4) {
          for (j <- 0 until 4) rd(8*j,8 bits) := Mux(published,rx(64+i*4+j),rx(i*4+j))
        }
      }
      default { re := True }
    }
  }
  val stop = aw && w && addr === base && lanes(0) && !wd(0)
  val mask = Cat((0 until 4).map(i => B(8 bits, default -> lanes(i))))
  val writable = addr(1 downto 0) === 0 && ((addr >= base && addr <= base+28 && addr =/= base+16) ||
    (addr >= base+64 && addr < base+128))
  when(aw && w) {
    aw := False; w := False; bv := True; be := False
    when(!writable) { be := True }
    .elsewhen(addr === base+20) { clear := (mask & wd).resized }
    .elsewhen(io.busy && !stop) { raise(9) := lanes.orR }
    .otherwise {
      switch(addr) {
        is(base) { when(lanes(0)) { ctrl := wd.resized } }
        is(base+4) {
          when(lanes(0)) { target(6 downto 0) := wd(6 downto 0) }
          when(lanes(1)) { target(11 downto 8) := wd(11 downto 8) }
        }
        is(base+8) { when(lanes(0)) { txLen := wd(6 downto 0).asUInt } }
        is(base+12) {
          when(lanes(0)) {
            val cmd = wd(1 downto 0).asUInt
            val sends = (host && cmd =/= 2) || (!host && cmd === 2)
            when(!active || wd(7 downto 2).orR || cmd === 0 || (sends && txLen > 64) ||
                 (cmd === 3 && (!host || txLen =/= 8 || target(11 downto 8).orR))) {
              raise(9) := True
            }.elsewhen(host) { op := cmd; phase := token }
            .elsewhen(cmd === 1) { outArm := True }
            .otherwise { inArm := True }
          }
        }
        is(base+24) { limit := ((limit.asBits & ~mask(23 downto 0)) | (wd & mask).resize(24)).asUInt }
        is(base+28) { when(lanes(0)) { outOne := wd(0); inOne := wd(1) } }
        for (i <- 0 until 16) {
          is(base+64+i*4) { tx(i) := (tx(i) & ~mask) | (wd & mask) }
        }
        default { be := True }
      }
    }
  }

  // Reflected LFSRs, least significant bit first on USB.
  def advance(seed: Bits, input: Bits, poly: Int): Bits =
    (0 until input.getWidth).foldLeft(seed) { (v,i) =>
      (v |>> 1) ^ Mux(v(0) ^ input(i), B(poly,seed.getWidth bits), B(0,seed.getWidth bits))
    }
  def crc5(x: Bits): Bits = ~advance(B(31,5 bits),x,0x14)
  def crc16(v: Bits,x: Bits): Bits = advance(v,x,0xa001)
  def pid(n: Int): Bits = B(((15-n)<<4)|n,8 bits)
  val OUT = pid(1); val IN = pid(9); val SETUP = pid(13)
  val DATA0 = pid(3); val DATA1 = pid(11)
  val ACK = pid(2); val NAK = pid(10); val STALL = pid(14)
  val endpoint = target(11 downto 8) ## target(6 downto 0)
  val tokenBits = crc5(endpoint) ## endpoint
  val one = Mux(op === 2,inOne,outOne && op =/= 3)
  val handshake = Reg(Bits(8 bits))
  val duplicate = RegInit(False)
  val index = Reg(UInt(7 bits)) init 0
  val payloadIndex = index - 1
  val octet = tx(payloadIndex(5 downto 2)).subdivideIn(8 bits)(payloadIndex(1 downto 0))
  val sendCrc = Reg(Bits(16 bits)) init 0xffff
  val sending = phase === token || phase === data || phase === reply
  io.txValid := active && sending
  io.txData := handshake
  when(phase === token) {
    io.txData := Mux(op === 3,SETUP,Mux(op === 2,IN,OUT))
    when(index === 1) { io.txData := tokenBits(7 downto 0) }
    when(index === 2) { io.txData := tokenBits(15 downto 8) }
  } elsewhen(phase === data) {
    io.txData := octet
    when(index === 0) { io.txData := Mux(one,DATA1,DATA0) }
    .elsewhen(index === txLen+1) { io.txData := ~sendCrc(7 downto 0) }
    .elsewhen(index === txLen+2) { io.txData := ~sendCrc(15 downto 8) }
  }
  def success(): Unit = {
    raise(0) := True
    when(op === 3) {
      outOne := True; inOne := True; outArm := False; inArm := False; raise(10) := True
    }.elsewhen(op === 2) { inOne := !inOne; inArm := False }
    .otherwise { outOne := !outOne; outArm := False }
  }
  def refused(p: Bits): Unit = {
    when(p === NAK) { raise(1) := True } otherwise { raise(2) := True }
  }
  val count, pendingLen = Reg(UInt(7 bits)) init 0
  val gotPid, lo, hi = Reg(Bits(8 bits))
  val recvCrc = Reg(Bits(16 bits)) init 0xffff
  val error = RegInit(False)
  when(phase === gap) { phase := data }
  when(io.txValid && io.txReady) {
    index := index + 1
    when(phase === token && index === 2) {
      index := 0; phase := Mux(op === 2,waitData,gap)
    } elsewhen(phase === data) {
      when(index === 0) { sendCrc := 0xffff }
      .elsewhen(index <= txLen) { sendCrc := crc16(sendCrc,octet) }
      .elsewhen(index === txLen+2) { index := 0; phase := waitAck }
    } elsewhen(phase === reply) {
      phase := idle; index := 0
      when(handshake =/= ACK) { refused(handshake) }
      .elsewhen(duplicate) { raise(8) := True }
      .otherwise { published := !published; rxLen := pendingLen; success() }
    }
  }

  val endPacket = receiving && !io.rxActive
  val fields = hi ## lo
  val tokenPid = gotPid === OUT || gotPid === IN || gotPid === SETUP
  val negative = gotPid === NAK || gotPid === STALL
  when(active && listening && io.rxActive) {
    receiving := True
    when(io.rxError) { error := True }
    when(io.rxValid) {
      when(count < 68) { count := count + 1 }
      when(count === 0) { gotPid := io.rxData; recvCrc := 0xffff }
      .otherwise {
        when(count === 1) { lo := io.rxData }
        when(count === 2) { hi := io.rxData }
        recvCrc := crc16(recvCrc,io.rxData)
        when(count <= 64) { rx((!published ## (count-1)(5 downto 0)).asUInt) := io.rxData }
      }
    }
  }
  when(endPacket) {
    receiving := False; error := False; count := 0; phase := idle; duplicate := False
    when(error) { raise(5) := True }
    .elsewhen(count === 0 || gotPid(7 downto 4) =/= ~gotPid(3 downto 0)) { raise(4) := True }
    .elsewhen(!host && tokenPid) {
      when(count =/= 3) { raise(4) := True }
      .elsewhen(fields(15 downto 11) =/= crc5(fields(10 downto 0))) { raise(3) := True }
      .elsewhen(fields(10 downto 0) === endpoint) {
        when(gotPid === IN) {
          op := 2
          when(ctrl(3) || ctrl(4) || !inArm || txLen > 64) {
            handshake := Mux(ctrl(3),STALL,NAK); phase := reply
          } otherwise { phase := data }
        } elsewhen(gotPid === OUT || !target(11 downto 8).orR) {
          op := Mux(gotPid === OUT,U(1,2 bits),U(3,2 bits)); phase := waitData
        }
      }
    }.elsewhen(host && negative && count === 1) { refused(gotPid) }
    .elsewhen(phase === waitAck && gotPid === ACK && count === 1) { success() }
    .elsewhen(phase === waitData && (gotPid === DATA0 || gotPid === DATA1)) {
      when(count < 3 || count > 67 || (op === 3 && (count =/= 11 || gotPid =/= DATA0))) { raise(4) := True }
      .elsewhen(recvCrc =/= 0xb001) { raise(3) := True }
      .otherwise {
        phase := reply; handshake := ACK; pendingLen := count-3
        when(!host && op =/= 3 && ctrl(3)) { handshake := STALL }
        .elsewhen((gotPid === DATA1) =/= one) { duplicate := True }
        .elsewhen(!host && op =/= 3 && (ctrl(4) || !outArm)) { handshake := NAK }
      }
    } elsewhen(host || phase =/= idle) { raise(4) := True }
  }
  val progress = (io.txValid && io.txReady) || (listening && io.rxActive && io.rxValid) || endPacket || phase === gap
  when(!io.busy || progress) { timer := 0 }
  .elsewhen(timer >= Mux(limit === 0,U(65535,24 bits),limit)-1) {
    raise(6) := True; timer := 0; phase := idle; receiving := False; count := 0; index := 0; error := False
  } otherwise { timer := timer+1 }
  when(stop || io.busReset) {
    phase := idle; receiving := False; count := 0; index := 0; timer := 0; error := False
    op := 0; rxLen := 0; outArm := False; inArm := False; outOne := False; inOne := False
    events := Mux(io.busReset && enabled && !stop,B(128,11 bits),B(0,11 bits))
    when(io.busReset) { target := 0 }
  }
}

object UsbGen extends App {
  val mhz = args.head.toInt
  Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
    targetDirectory = s"Peripheral/Usb/test/target/$mhz").generateVerilog(AxiLite4Usb())
}
