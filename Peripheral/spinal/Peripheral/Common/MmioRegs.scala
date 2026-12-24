package CPU_TEST.peripheral.Common

import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb.Apb3SlaveFactory
import spinal.lib.bus.amba4.axi.Axi4SlaveFactory
import spinal.lib.bus.amba4.axilite.AxiLite4SlaveFactory
import spinal.lib.bus.misc.{BusSlaveFactory, SingleMapping}

/** 外设共用的 32 位寄存器访问。只处理总线事务，不保存外设状态。 */
case class MmioRegs(base: BigInt, bus: BusSlaveFactory, readWidth: Int = 32) extends Area {
  require(bus.busDataWidth == 32 && base >= 0 && base % 4 == 0)
  val data = Bits(32 bits)
  bus.nonStopWrite(data)
  val strb = Option(bus.writeByteEnable()).getOrElse(B"1111")
  private val mask = Bits(32 bits)
  for (i <- 0 until 4) mask(i * 8, 8 bits) := B(8 bits, default -> strb(i))
  private val selected = data & mask

  // isWriting 只在写握手时有效，等待期间、未选中字节均不提交。
  def writing(offset: Int, enabled: Bool): Bool = bus.isWriting(base + offset) && enabled

  // 每个寄存器只接一次。用 Core 返回的当前值补齐未写字节，不用背压中的读快照。
  def rw(offset: Int, access: (Bits, Bool) => Bits): Unit = {
    val merged = Bits(32 bits)
    val write = Bool()
    val current = access(merged, write)
    write := writing(offset, strb((current.getWidth - 1) / 8 downto 0).orR)
    merged := (current.resize(32) & ~mask) | selected
    read(offset, current)
  }

  // 只写位命令（如 GPIO SET/CLR）：未选中字节传零，不能合并旧值。
  def wo(offset: Int, access: (Bits, Bool) => Unit): Unit =
    access(selected, writing(offset, strb.orR))

  def w1c(offset: Int, access: (Bits, Bool) => Bits): Unit =
    read(offset, access(selected, writing(offset, strb.orR)))

  def waitWrite(offset: Int, blocked: Bool): Unit = {
    bus.onWritePrimitive(SingleMapping(base + offset), haltSensitive = false, null) {
      when(blocked) { bus.writeHalt() }
    }
  }

  // readHalt 是外设尚未给出数据，不能把这段时间当成 RVALID 背压。
  private val waiting = Bool(); waiting := False
  private val stall = bus match {
    case b: Axi4SlaveFactory     => b.readDataStage.valid && !waiting && !b.readOccur
    case b: AxiLite4SlaveFactory => b.readDataStage.valid && !waiting && !b.readOccur
    case _: Apb3SlaveFactory     => False
  }
  private val held = RegNext(stall) init False
  private val snapshot = Reg(Bits(readWidth bits))
  def onStall(offset: Int)(action: => Unit): Unit = {
    bus.onReadPrimitive(SingleMapping(base + offset), haltSensitive = false, null) {
      when(stall) { action }
    }
  }
  def read(offset: Int, value: Bits): Unit = {
    require(value.getWidth <= readWidth)
    if (bus.isInstanceOf[Apb3SlaveFactory]) bus.read(value, base + offset)
    else {
      onStall(offset) { when(!held) { snapshot := value.resized } }
      bus.read(Mux(held, snapshot, value.resize(readWidth)), base + offset)
    }
  }

  // 仅供精简 UART 的阻塞读：首个有效响应取走字节，背压时由 snapshot 持有。
  def readBlocking(offset: Int, value: Bits, valid: Bool)(take: => Unit): Unit = {
    read(offset, value)
    bus.onReadPrimitive(SingleMapping(base + offset), haltSensitive = false, null) {
      when(!held) {
        when(valid) { take } otherwise { waiting := True; bus.readHalt() }
      }
    }
  }

  // 首拍读空的响应被阻塞时，随后入队的数据不能被这笔读弹出。
  def onPop(offset: Int, valid: Bool)(pop: => Unit): Unit = {
    val savedValid = RegNextWhen(valid, stall && !held)
    bus.onRead(base + offset) { when(Mux(held, savedValid, valid)) { pop } }
  }
}
