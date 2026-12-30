package CPU_TEST.peripheral.Gtim

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Common.Dio
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb.Apb3Config
import spinal.lib.bus.amba4.axilite.AxiLite4

/** 级联验证：两个独立的 AXI-Lite 端口，主计时器 TRGO 接从计时器 ITR0。 */
case class GeneralTimerChainTb(base: BigInt) extends Component {
  noIoPrefix()
  val io = new Bundle {
    val masterAxi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val slaveAxi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val dio = Dio(4)
    val etr = in Bool()
    val itr = in Bits(4 bits)
  }
  val masterTimer = AxiLite4Gtim(base)
  val slaveTimer = AxiLite4Gtim(base)
  masterTimer.io.axi << io.masterAxi
  slaveTimer.io.axi << io.slaveAxi
  masterTimer.io.dio.i := io.dio.i
  io.dio.o := masterTimer.io.dio.o
  io.dio.oen := masterTimer.io.dio.oen
  masterTimer.io.etr := io.etr
  masterTimer.io.itr := io.itr
  slaveTimer.io.dio.i := 0
  slaveTimer.io.etr := False
  slaveTimer.io.itr := B"000" ## masterTimer.io.trgo
}

object GtimRegression extends App {
  for (mhz <- Seq(50, 80, 100)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"target/gtim/$mhz").generateVerilog(
        AxiLite4Gtim(0, assumeSimultaneousAwW = true, withCascade = true))
  }
}

object GtimGen extends App {
  Sys.spinalConfig.generateVerilog(Axi4Gtim(0, PeripheralConfig.Axi4Cfg))
  Sys.spinalConfig.generateVerilog(AxiLite4Gtim(0))
  Sys.spinalConfig.generateVerilog(Apb3Gtim(0, Apb3Config(addressWidth = 8, dataWidth = 32)))
  Sys.spinalConfig.generateVerilog(AxiGeneralTimer(0))
  Sys.spinalConfig.generateVerilog(GeneralTimerChainTb(0x40004000L))
}
