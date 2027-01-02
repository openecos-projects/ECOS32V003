package CPU_TEST.peripheral.Dma

import CPU_TEST.Soc.{Resources, SystemMap}
import spinal.core._
import spinal.lib.bus.amba4.axi.Axi4

/** One item at a time. The context is stable from selection to B (or an error). */
class DmaEngine(m: Axi4, expanded: Boolean, withAdc: Boolean) extends Area {
  object Phase extends SpinalEnum { val idle, address, check, read, receive, write, response = newElement() }
  import Phase._
  val state = RegInit(idle)
  val free = state === idle
  val launch, probeOnly, captureAbort = Bool()
  val ctrl = Bits(16 bits)
  val offset = UInt(16 bits)
  val pBase, mBase = UInt(32 bits)
  val source = UInt(6 bits)
  val group = UInt(5 bits)
  val badConfig = Bool()
  val done, failed = Bool()
  val cause = UInt(4 bits)
  done := False; failed := False; cause := 0

  private def advance(base: UInt, inc: Bool, size: UInt) =
    base + Mux(inc, (offset << size).resize(32), U(0,32 bits))
  val pSize = ctrl(9 downto 8).asUInt
  val mSize = ctrl(11 downto 10).asUInt
  val toPeripheral = ctrl(4)
  val pAddr, mAddr = Reg(UInt(32 bits)) init 0
  val src = Mux(toPeripheral, mAddr, pAddr)
  val dst = Mux(toPeripheral, pAddr, mAddr)
  val srcSize = Mux(toPeripheral, mSize, pSize)
  val dstSize = Mux(toPeripheral, pSize, mSize)
  def aligned(addr: UInt, size: UInt) = size === 0 || (size === 1 && !addr(0)) ||
    (size === 2 && addr(1 downto 0) === 0)
  def memory(addr: UInt, writing: Bool) = SystemMap.bank0.hit(addr) || SystemMap.bank1.hit(addr) ||
    (!writing && SystemMap.flash.hit(addr))

  // MMIO is opt-in. Never issue a destructive peripheral read before checking the destination.
  val extraTimer = if (expanded) Resources.timers.map(t => pAddr(31 downto 12) === (t.address >> 12)).reduce(_ || _) else False
  val timer = extraTimer || pAddr(31 downto 12) === (SystemMap.gtimBase >> 12) ||
    pAddr(31 downto 12) === (SystemMap.atimBase >> 12)
  val regOffset = pAddr(11 downto 0)
  val dmar = timer && regOffset === 0x4c
  val timerData = timer && (regOffset === 0x24 || regOffset === 0x2c || dmar ||
    (regOffset >= 0x34 && regOffset <= 0x40))
  val gpioData = Mux(toPeripheral, pAddr === 0x40000000L || pAddr === 0x4000000cL ||
    pAddr === 0x40000010L, pAddr === 0x40000004L)
  val pAllowed = Bool()
  pAllowed := False
  switch(source) {
    is(0,20,21) { pAllowed := memory(pAddr, toPeripheral) }
    is(1,2) { pAllowed := pAddr === 0x40001004L && pSize === 0 && toPeripheral === (source === 2) && !ctrl(6) }
    is(3,4) { pAllowed := pAddr === 0x40005008L && toPeripheral === (source === 4) && !ctrl(6) }
    is(5) { pAllowed := pAddr === 0x40006014L && !toPeripheral && pSize === 0 && !ctrl(6) }
    is(6) { pAllowed := pAddr === 0x40006008L && toPeripheral && pSize === 0 && !ctrl(6) }
    if (withAdc) {
      is(52) { pAllowed := pAddr === Resources.adc+0x10 && !toPeripheral && pSize === 2 && !ctrl(6) }
    }
    if (expanded) {
      for (leaf <- Resources.serial; tx <- 0 to 1) {
        val spi = leaf == Resources.spi2
        val offset = if (spi || leaf == Resources.i2c2) 8 else 4
        val reg = if (leaf == Resources.i2c2 && tx == 0) 0x14 else offset
        is(leaf.request+tx) {
          pAllowed := pAddr === leaf.address+reg && (if (spi) True else pSize === 0) &&
            (if (tx == 1) toPeripheral else !toPeripheral) && !ctrl(6)
        }
      }
    }
    default {
      pAllowed := (source <= 19 || source === 31 || (if (expanded) source >= 40 && source <= 51 else False)) && (memory(pAddr,toPeripheral) ||
        (!ctrl(6) && pSize === 2 && (timerData || gpioData)))
    }
  }
  val permitted = pAllowed && memory(mAddr,!toPeripheral) &&
    (group === 0 || (group <= 17 && dmar && ((source >= 7 && source <= 19) || (source >= 40 && source <= 51))))

  // The memory controllers return aligned words. Narrow transfers select byte lanes via WSTRB.
  def lanes(size: UInt) = Mux(size === 0, B"0001", Mux(size === 1, B"0011", B"1111"))
  val readMask = Mux(srcSize === 0, B(255,32 bits), Mux(srcSize === 1, B(65535,32 bits), B(0xffffffffL,32 bits)))
  val dstMask = Mux(dstSize === 0, B(255,32 bits), Mux(dstSize === 1, B(65535,32 bits), B(0xffffffffL,32 bits)))
  val data = Reg(Bits(32 bits)) init 0
  val awSent, wSent = RegInit(False)
  m.ar.valid := state === read
  m.ar.addr := (src & U(0xfffffffcL,32 bits))
  m.ar.size := 2; m.ar.len := 0; m.ar.burst := B"01"
  m.r.ready := state === receive
  m.aw.valid := state === write && !awSent
  m.aw.addr := (dst & U(0xfffffffcL,32 bits))
  m.aw.size := 2; m.aw.len := 0; m.aw.burst := B"01"
  m.w.valid := state === write && !wSent
  m.w.strb := lanes(dstSize) |<< dst(1 downto 0)
  m.w.data := data |<< (dst(1 downto 0) << 3)
  m.w.last := True
  m.b.ready := state === response

  def fail(code: Int): Unit = { failed := True; cause := code; state := idle }
  switch(state) {
    is(idle) { when(launch) { state := address } }
    is(address) {
      pAddr := advance(pBase,ctrl(6),pSize)
      mAddr := advance(mBase,ctrl(7),mSize)
      state := check
    }
    is(check) {
      when(badConfig || pSize === 3 || mSize === 3) { fail(1) }
        .elsewhen(!aligned(src,srcSize) || !aligned(dst,dstSize)) { fail(2) }
        .elsewhen(!permitted) { fail(3) }
        .elsewhen(probeOnly || captureAbort) { state := idle }
        .otherwise { state := read }
    }
    is(read) { when(m.ar.fire) { state := receive } }
    is(receive) {
      when(m.r.fire) {
        when(m.r.resp =/= 0 || !m.r.last) { fail(4) } otherwise {
          data := (m.r.data |>> (src(1 downto 0) << 3)) & readMask & dstMask
          state := write
        }
      }
    }
    is(write) {
      when(m.aw.fire) { awSent := True }
      when(m.w.fire) { wSent := True }
      when((awSent || m.aw.fire) && (wSent || m.w.fire)) {
        awSent := False; wSent := False; state := response
      }
    }
    is(response) {
      when(m.b.fire) {
        when(m.b.resp =/= 0) { fail(5) } otherwise { done := True; state := idle }
      }
    }
  }
}
