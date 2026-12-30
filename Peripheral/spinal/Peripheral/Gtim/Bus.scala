package CPU_TEST.peripheral.Gtim

import CPU_TEST.peripheral.Common.{Dio, TimerCascade}
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4.axilite._
import spinal.lib.bus.misc.{BusSlaveFactory, SizeMapping}

class GtimAxiIo[T <: Data with IMasterSlave](port: => T) extends Bundle {
  val axi = slave(port)
}

trait GtimIo extends Bundle {
  val dio = Dio(4)
  val etr = in Bool()
  val itr = in Bits(4 bits)
  val trgo = out Bool()
  val irq = out Bool()
  val dmaUpdate = out Bool()
  val dmaCapture, dmaOver = out Bits(4 bits)
  val dmaTrigger = out Bool()
}

/** AXI 在工厂接收每个读地址时取快照，与 ID/LAST 同步；APB 在访问阶段直接读。 */
case class GtimBus(ADDR_BASE: BigInt, bus: BusSlaveFactory, io: GtimIo, cfg: GtimConfig,
                   readAddr: UInt, readFire: Bool, cascade: Option[TimerCascade] = None) extends Area {
  private val size = BigInt(1) << readAddr.getWidth
  require(bus.busDataWidth == 32 && ADDR_BASE >= 0 && ADDR_BASE % 4 == 0 && ADDR_BASE + 0x50 <= size)
  private val core = GtimCore(io.dio, io.etr, io.itr, cfg, cascade)
  io.irq := core.cr_irq()
  io.trgo := core.cr_trgo()
  io.dmaUpdate := core.cr_dma_update()
  io.dmaCapture := core.cr_dma_capture()
  io.dmaOver := RegNext(core.over) init 0
  io.dmaTrigger := core.cr_dma_trigger()

  private val space = SizeMapping(0, size)
  private val writeFire = Bool()
  writeFire := False
  bus.onWritePrimitive(space, haltSensitive = true, null) { writeFire := True }
  private val data = Bits(32 bits)
  bus.nonStopWrite(data)
  private val strb = Option(bus.writeByteEnable()).getOrElse(B"1111")
  private val mask = Bits(32 bits)
  for (i <- 0 until 4) mask(i * 8, 8 bits) := B(8 bits, default -> strb(i))

  // 先完整译码，再缩为窗口内的字索引，避免高地址或 DBA+index 溢出别名。
  private def word(addr: UInt): UInt = {
    val delta = addr - U(ADDR_BASE, addr.getWidth bits)
    Mux(delta < 0x50, delta(6 downto 2).resize(6), U(63, 6 bits))
  }
  private val rawRead = word(readAddr)
  private val rawWrite = word(bus.writeAddress())
  private val readWord = cloneOf(rawRead)
  private val writeWord = cloneOf(rawWrite)
  readWord := rawRead
  writeWord := rawWrite
  if (cfg.withDmar) {
    val readWindow = readFire && rawRead === 0x13
    val writeWindow = rawWrite === 0x13 && strb.orR
    // 同时访问同一个自动索引时先读后写，不能吞掉一次推进。
    if (!bus.isInstanceOf[Apb3SlaveFactory]) when(readWindow && writeWindow) { bus.writeHalt() }
    val advance = Bool()
    val target = core.cr_dmar_word(advance)
    val wide = target === 9 || target === 11 || (target >= 13 && target <= 16)
    val byteOnly = target === 1 || target === 5 || target === 12
    val selected = Mux(wide, strb.orR, Mux(byteOnly, strb(0), strb(1 downto 0).orR))
    advance := readWindow || (writeFire && writeWindow && selected)
    when(rawRead === 0x13) { readWord := target }
    when(rawWrite === 0x13) { writeWord := target }
  }

  private val value = Bits(32 bits)
  value := 0
  private def map(offset: Int, access: (Bits, Bool) => Bits): Unit = {
    val write = Bool()
    val merged = Bits(32 bits)
    val current = access(merged, write)
    val lanes = strb((current.getWidth - 1) / 8 downto 0)
    write := writeFire && writeWord === offset / 4 && lanes.orR
    // SR 未选中的字节写 1 保留，EGR 读回恒零，普通寄存器合并实时值。
    val keep = if (offset == 0x10) B(0xffffffffL, 32 bits) else current.resize(32)
    merged := (keep & ~mask) | (data & mask)
    when(readWord === offset / 4) { value := current.resized }
  }
  map(0x00, core.cr_cr1)
  map(0x04, core.cr_cr2)
  map(0x08, core.cr_smcr)
  map(0x0c, core.cr_dier)
  map(0x10, core.cr_sr)
  map(0x14, core.cr_egr)
  map(0x18, core.cr_ccmr(0))
  map(0x1c, core.cr_ccmr(1))
  map(0x20, core.cr_ccer)
  map(0x24, core.cr_cnt)
  map(0x28, core.cr_psc)
  map(0x2c, core.cr_arr)
  map(0x30, core.cr_rcr)
  for (i <- 0 until 4) {
    val offset = 0x34 + i * 4
    map(offset, core.cr_ccr(i))
    core.cr_ccr_taken(i, readFire && readWord === offset / 4)
  }
  if (cfg.withDmar) map(0x48, core.cr_dcr)
  private val response = if (bus.isInstanceOf[Apb3SlaveFactory]) value else RegNextWhen(value, readFire)
  bus.readPrimitive(response, space, 0, null)
}

case class Axi4Gtim(ADDR_BASE: BigInt, axiCfg: Axi4Config, cfg: GtimConfig = GtimConfig()) extends Component {
  noIoPrefix()
  val io = new GtimAxiIo(Axi4(axiCfg)) with GtimIo
  private val factory = Axi4SlaveFactory(io.axi)
  val bus = GtimBus(ADDR_BASE, factory, io, cfg, factory.readCmd.addr, factory.readCmd.fire)
}

case class AxiLite4Gtim(ADDR_BASE: BigInt, cfg: GtimConfig = GtimConfig(),
                        assumeSimultaneousAwW: Boolean = false, withCascade: Boolean = false) extends Component {
  noIoPrefix()
  val io = new GtimAxiIo(AxiLite4(PeripheralConfig.Axi4LiteCfg)) with GtimIo {
    val cascade = withCascade generate TimerCascade()
  }
  private val port = if (assumeSimultaneousAwW) io.axi
                     else io.axi.pipelined(aw = StreamPipe.FULL, w = StreamPipe.FULL)
  private val factory = new AxiLite4SlaveFactory(port, useWriteStrobes = true)
  val bus = GtimBus(ADDR_BASE, factory, io, cfg, port.ar.addr, port.ar.fire, Option(io.cascade))
}

case class Apb3Gtim(ADDR_BASE: BigInt, apbCfg: Apb3Config, cfg: GtimConfig = GtimConfig()) extends Component {
  noIoPrefix()
  val io = new GtimIo { val apb = slave(Apb3(apbCfg)) }
  private val factory = Apb3SlaveFactory(io.apb)
  val bus = GtimBus(ADDR_BASE, factory, io, cfg, io.apb.PADDR, factory.doRead)
}

/** 保留原 AXI-Lite 实例化参数和 Verilog 模块名，不引入额外硬件层级。 */
object AxiGeneralTimer {
  def apply(ADDR_BASE: BigInt, withInputFilter: Boolean = true, withSlaveModes: Boolean = true,
            withEncoder: Boolean = true, withDmar: Boolean = true,
            assumeSimultaneousAwW: Boolean = false): AxiLite4Gtim = {
    val cfg = GtimConfig(withInputFilter, withSlaveModes, withEncoder, withDmar)
    AxiLite4Gtim(ADDR_BASE, cfg, assumeSimultaneousAwW).setDefinitionName("AxiGeneralTimer")
  }
}
