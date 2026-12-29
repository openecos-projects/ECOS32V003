package bench.xbar

import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.misc.SizeMapping

// The cut is immediately before each memory controller and the shared MMIO bridge.
class Fabric(kind: String) extends Component {
  noIoPrefix()
  setDefinitionName(kind)
  val single = kind.startsWith("Single")
  val regions = Seq(SizeMapping(0x10000000L,2048), SizeMapping(0x20000000L,16*1024*1024),
    SizeMapping(0x30000000L,8*1024*1024), SizeMapping(0x40000000L,0x8000)) ++
    (if(kind == "Single4") Nil else Seq(SizeMapping(0x10000800L,2048)))
  val dst = PeripheralConfig.Axi4Cfg
  // Single fixed ID per initiator, one downstream bit for the initiator tag.
  val src = if(single) dst else dst.copy(idWidth = 0)
  val io = new Bundle {
    val m = Vec(slave(Axi4(src)),if(single) 1 else 2)
    val s = Vec(master(Axi4(dst)),regions.size)
  }
  if(kind.startsWith("Factory")) {
    val f = Axi4CrossbarFactory()
    if(kind != "FactoryDefault") f.pendingMax = 1
    f.lowLatency = kind == "FactoryFast"
    io.s.zip(regions).foreach { case (port, region) => f.addSlave(port,region) }
    io.m.foreach(port => f.addConnection(port,io.s.toSeq))
    f.build()
  } else {
    val dec = io.m.map { p =>
      val r = Axi4ReadOnlyDecoder(src,regions,pendingMax=1)
      val w = Axi4WriteOnlyDecoder(src,regions,pendingMax=1)
      p >> r.io.input
      p >> w.io.input
      (r,w)
    }
    for(i <- regions.indices) {
      if(single) {
        dec.head._1.io.outputs(i) >> io.s(i)
        dec.head._2.io.outputs(i) >> io.s(i)
      } else {
        val r = Axi4ReadOnlyArbiter(dst,2)
        val w = Axi4WriteOnlyArbiter(dst,2,routeBufferSize=1)
        for(j <- 0 until 2) {
          dec(j)._1.io.outputs(i) >> r.io.inputs(j)
          dec(j)._2.io.outputs(i) >> w.io.inputs(j)
        }
        r.io.output >> io.s(i)
        w.io.output >> io.s(i)
      }
    }
  }
}
// Exercise real registered SRAM targets and the same ID removal / unburst path as Soc.
class Connected(kind: String) extends Component {
  import CPU_TEST.peripheral.Sram.AxiSram
  import CPU_TEST.peripheral.Atim.AxiLite4Atim
  import spinal.lib.bus.amba4.axilite.AxiLite4Utils._
  setDefinitionName(kind + "System")
  noIoPrefix()
  val io = new Bundle { val m = Vec(slave(Axi4(PeripheralConfig.Axi4Cfg.copy(idWidth=0))),2) }
  val fabric = new Fabric(kind)
  for(i <- 0 until 2) io.m(i) >> fabric.io.m(i)
  for(i <- Seq(0,4)) {
    val bank = AxiSram(fabric.regions(i))
    fabric.io.s(i) >> bank.io.axi
  }
  for(i <- Seq(1,2)) fabric.io.s(i).setBlocked()
  val atim = AxiLite4Atim(0x40007000L)
  atim.io.ch.i := 0; atim.io.bkin := False; atim.io.etr := False; atim.io.itr := 0
  val rd = Axi4Unburster(Axi4IdRemover(fabric.io.s(3).toReadOnly()),1,1)
  val wr = Axi4Unburster(Axi4IdRemover(fabric.io.s(3).toWriteOnly()),1,1)
  val map = Seq(SizeMapping(0x40007000L,4096))
  val r = Axi4ReadOnlyDecoder(rd.config,map,1)
  val w = Axi4WriteOnlyDecoder(wr.config,map,1)
  rd >> r.io.input; wr >> w.io.input
  atim.io.axi << r.io.outputs(0).toLite()
  atim.io.axi << w.io.outputs(0).toLite()
}
object Generate extends App {
  for(k <- Seq("Single4","Single5","FactoryDefault","FactoryOne","FactoryFast","Compact")) {
    SpinalConfig(targetDirectory="target/xbar", defaultConfigForClockDomains=ClockDomainConfig(resetActiveLevel=LOW))
      .generateVerilog(new Fabric(k))
    if(k == "Compact" || k == "FactoryFast")
      SpinalConfig(targetDirectory="target/xbar",defaultConfigForClockDomains=ClockDomainConfig(resetActiveLevel=LOW))
        .generateVerilog(new Connected(k))
  }
}
