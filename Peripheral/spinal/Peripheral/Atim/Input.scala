package CPU_TEST.peripheral.Atim

import spinal.core._
import spinal.lib._

/** progress counts preceding matching samples, so N=8 only needs three bits. */
class InputFilter(pin: Bool, filled: Bool, phase: UInt, code: UInt, ckd: UInt, restart: Bool) extends Area {
  val shift = Vec(Seq(0,0,0,0,1,1,2,2,3,3,4,4,4,5,5,5).map(x => U(x, 3 bits)))
  val limit = Vec(Seq(0,1,3,7,5,7,5,7,5,7,4,5,7,4,5,7).map(x => U(x, 3 bits)))(code)
  val k = Mux(code < 4, U(0, 3 bits), shift(code) + ckd.resize(3))
  val sample = Vec(True +: (1 to 7).map(n => phase(n-1 downto 0).andR))(k)
  val stable, candidate, ready = RegInit(False)
  val progress = Reg(UInt(3 bits)) init 0
  when(restart || !filled) { ready := False; progress := 0 }
    .elsewhen(sample) {
      when(ready && stable === pin) { progress := 0 }
        .elsewhen(!ready && candidate =/= pin && limit =/= 0) {
          candidate := pin; progress := 1
        }.elsewhen(progress === limit) {
          stable := pin; ready := True; progress := 0
        }.otherwise { progress := progress + 1 }
    }
  val level = Mux(code === 0, pin, stable)
  val valid = filled && !restart && (code === 0 || ready)
  val previous = RegNext(level) init False
  val armed = valid && (RegNext(valid) init False)
  val rise = armed && level && !previous
  val fall = armed && !level && previous
}

class EdgeDivider(event: Bool, divisor: UInt, clear: Bool) extends Area {
  val count = Reg(UInt(3 bits)) init 0
  val terminal = Vec(Seq(0,1,3,7).map(x => U(x, 3 bits)))(divisor)
  val fire = event && !clear && count === terminal
  when(clear || fire) { count := 0 } elsewhen(event) { count := count + 1 }
}

class Inputs(t: AxiLite4Atim, c: AtimCore) extends Area {
  import t.io._
  import c.{cr1,cr2,smcr,ccer,cm,nextCm,nextCr1,nextCr2,nextSmcr,nextCcer}
  val sync = BufferCC(etr ## ch.i, init = B(0, 5 bits), bufferDepth = 2)
  val filled = RegNext(RegNext(True) init False) init False
  val phase = Reg(UInt(7 bits)) init 0
  phase := phase + 1
  val ckd = cr1(9 downto 8).asUInt
  def changed(f: Bits, n: Bits) = f =/= n || (f.asUInt >= 4 && ckd =/= nextCr1(9 downto 8).asUInt)
  val ti1 = Mux(cr2(7), sync(2 downto 0).xorR, sync(0))
  def ti(i: Int) = if(i == 0) ti1 else sync(i)
  val line = Array.tabulate(4) { i => new Area {
    val sel = cm(i)(1 downto 0)
    val direct = sel === 1
    val cross = sel === 2
    val sourceChange = if(i < 2) (if(i == 0) direct else cross) && cr2(7) =/= nextCr2(7) else False
    val restart = sourceChange || sel =/= nextCm(i)(1 downto 0) ||
      ((direct || cross) && changed(cm(i)(7 downto 4), nextCm(i)(7 downto 4)))
    val filter = new InputFilter(Mux(cross, ti(i^1), ti(i)), filled, phase, cm(i)(7 downto 4).asUInt, ckd, restart)
    val pol = ccer(i)(1)
    val invert = pol =/= nextCcer(i)(1)
    val up = Mux(pol, filter.fall, filter.rise)
    val both = filter.rise || filter.fall
    val trigger = direct && !invert && up
    val level = direct && filter.valid && (filter.level ^ pol)
  }}
  val etReset = changed(smcr(11 downto 8), nextSmcr(11 downto 8)) || smcr(15) =/= nextSmcr(15)
  val ef = new InputFilter(sync(4) ^ smcr(15), filled, phase, smcr(11 downto 8).asUInt, ckd, etReset)
  val etClear = etReset || smcr(13 downto 12) =/= nextSmcr(13 downto 12)
  val etEdge = new EdgeDivider(ef.rise, smcr(13 downto 12).asUInt, etClear).fire
  val selected = RegInit(False)
  when(etClear || ef.fall) { selected := False } elsewhen(etEdge) { selected := True }
  val etLevel = !etClear && (etEdge || (selected && !ef.fall))
  val a = line(0); val b = line(1)
  val ts = smcr(6 downto 4).asUInt
  val pulseMask = if (t.withCascade) B"00" ## cascade.itr1IsPulse ## cascade.itr0IsPulse else B"0000"
  val itrRise = itr & (~(RegNext(itr) init 0) | pulseMask)
  val trig = Vec(itrRise.asBools ++ Seq(a.direct && a.both, a.trigger, b.trigger, etEdge))(ts)
  val gate = Vec(itr.asBools ++ Seq(a.direct && a.both, a.level, b.level, etLevel))(ts)
  val sms = smcr(2 downto 0).asUInt
  val encoder = sms >= 1 && sms <= 3
  val encStep = a.direct && b.direct && a.filter.armed && b.filter.armed && !a.invert && !b.invert &&
    (a.both ^ b.both) && ((sms(0) && b.both) || (sms(1) && a.both))
  val encDown = a.level ^ b.level ^ a.both
  val capture = Vec((0 until 4).map { i =>
    val l = line(i)
    val edge = Mux(l.sel === 3, trig, Mux(l.pol && ccer(i)(3), l.both, l.up))
    val clear = l.restart || !ccer(i)(0) || ccer(i) =/= nextCcer(i) || cm(i)(3 downto 2) =/= nextCm(i)(3 downto 2) ||
      (l.sel === 3 && smcr(6 downto 4) =/= nextSmcr(6 downto 4))
    new EdgeDivider(edge && l.sel =/= 0, cm(i)(3 downto 2).asUInt, clear).fire
  })
}
