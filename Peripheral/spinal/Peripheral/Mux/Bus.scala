package CPU_TEST.peripheral.Mux

import CPU_TEST.peripheral.Common.{Dio, MmioRegs}
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb.{Apb3, Apb3Config, Apb3SlaveFactory}
import spinal.lib.bus.amba4.axi.{Axi4, Axi4Config, Axi4SlaveFactory}
import spinal.lib.bus.amba4.axilite.{AxiLite4, AxiLite4SlaveFactory}
import spinal.lib.bus.misc.BusSlaveFactory

case class MuxBus(ADDR_BASE: BigInt, pad: Dio, function: Vec[Dio], cfg: MuxConfig)(busCtrl: BusSlaveFactory)
    extends Area {
  require(ADDR_BASE + 0x100 + cfg.functionCount * 4 <= (BigInt(1) << busCtrl.readAddress().getWidth))
  val core = MuxCore(pad, function, cfg)
  private val reg = MmioRegs(ADDR_BASE, busCtrl, readWidth = 32)
  for (p <- 0 until cfg.pinCount) reg.rw(4 * p, core.cr_out_sel(p))
  for (f <- 0 until cfg.functionCount) reg.rw(0x100 + 4 * f, core.cr_in_sel(f))
  require(ADDR_BASE + 0x530 <= (BigInt(1) << busCtrl.readAddress().getWidth))
  def locks(bits: Bits, offset: Int): Unit = for (first <- 0 until bits.getWidth by 32) {
    val part = bits(first, (bits.getWidth-first).min(32) bits)
    reg.read(offset + first/8, part)
    reg.wo(offset + first/8, (data, fire) => when(fire) {
      bits(first, part.getWidth bits) := part | data.resize(part.getWidth)
    })
  }
  locks(core.outLocks,0x500)
  locks(core.inLocks,0x508)
  reg.read(0x528,core.invalid.asBits)
  reg.wo(0x528,core.clearFault)
}

case class AxiLite4Mux(ADDR_BASE: BigInt, cfg: MuxConfig = MuxConfig(),
                       assumeSimultaneousAwW: Boolean = true) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val pad = Dio(cfg.pinCount)
    val function = Vec.fill(cfg.functionCount)(Dio(1).flip())
  }
  val port = if (assumeSimultaneousAwW) io.axi
             else io.axi.pipelined(aw = StreamPipe.FULL, w = StreamPipe.FULL)
  val bus = MuxBus(ADDR_BASE, io.pad, io.function, cfg)(new AxiLite4SlaveFactory(port, useWriteStrobes = true))
}

case class Axi4Mux(ADDR_BASE: BigInt, axiConfig: Axi4Config, cfg: MuxConfig = MuxConfig()) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(axiConfig))
    val pad = Dio(cfg.pinCount)
    val function = Vec.fill(cfg.functionCount)(Dio(1).flip())
  }
  val bus = MuxBus(ADDR_BASE, io.pad, io.function, cfg)(Axi4SlaveFactory(io.axi))
}

case class Apb3Mux(ADDR_BASE: BigInt, apbConfig: Apb3Config, cfg: MuxConfig = MuxConfig()) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val apb = slave(Apb3(apbConfig))
    val pad = Dio(cfg.pinCount)
    val function = Vec.fill(cfg.functionCount)(Dio(1).flip())
  }
  val bus = MuxBus(ADDR_BASE, io.pad, io.function, cfg)(Apb3SlaveFactory(io.apb))
}

/** 保留现有 SoC 的参数和 RTL 端口，不新增包装层。 */
object AxiLiteMux {
  def apply(ADDR_BASE: BigInt, PinCount: Int, FunctionCount: Int = 32,
            withInputSync: Boolean = false, withOutputRegister: Boolean = false): AxiLite4Mux =
    AxiLite4Mux(ADDR_BASE, MuxConfig(PinCount, FunctionCount, withInputSync, withOutputRegister))
      .setDefinitionName("AxiLiteMux")
}
