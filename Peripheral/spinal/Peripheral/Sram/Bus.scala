package CPU_TEST.peripheral.Sram

import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.misc.SizeMapping

/** AXI4 单端口 SRAM：读写按拍轮流授权，引脚寄存由 Driver 负责。 */
case class AxiSram(mapping: SizeMapping) extends Component {
  require(mapping.base % 4 == 0 && mapping.size % 4 == 0 && mapping.size.isValidInt)
  private val words = mapping.size.toInt / 4
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(PeripheralConfig.Axi4Cfg))
  }

  val port = Axi4(io.axi.config)
  port << io.axi.toWriteOnly()
  val busCtrl = Axi4SlaveFactory(port)
  val driver = SramDriver(words)

  // 命令寄存、同步访问、Q 寄存共三拍。发读时预留响应空间，写不受 R 背压影响。
  val depth = 3
  val pending = Reg(UInt(log2Up(depth + 1) bits)) init 0
  val room = pending =/= depth || io.axi.r.fire
  val ar = io.axi.ar.unburstify
  when(ar.fire =/= io.axi.r.fire) {
    pending := Mux(ar.fire, pending + 1, pending - 1)
  }
  val writeTurn = RegInit(False)
  val writePending = busCtrl.writeJoinEvent.valid && port.b.isFree
  port.ar.translateFrom(ar.haltWhen(!room || (writeTurn && writePending))) { (cmd, beat) =>
    cmd.assignSomeByName(beat.fragment)
    cmd.len := 0
  }
  when(port.b.isStall || ar.fire) { busCtrl.writeHalt() }
  when(ar.fire || busCtrl.writeOccur) { writeTurn := ar.fire }

  // 截取字地址前逐拍检查窗口，命中位和原始 LAST 与宏的 Q 对齐。
  val readHit = mapping.hit(ar.addr)
  val writeAddr = busCtrl.writeAddress()
  val writeHit = mapping.hit(writeAddr)
  val write = busCtrl.writeOccur && writeHit
  // Bank 1 starts at +8 KiB but has a 12 KiB extent. Raw low address bits would alias.
  val offset = mapping.removeOffset(Mux(write, writeAddr, ar.addr))
  val word = offset(offset.high downto 2)
  driver.dr_access(ar.fire && readHit, write, word, port.w.data, busCtrl.writeByteEnable())

  // 工厂的响应级对应命令寄存器。其后两拍元数据跟随宏和 Q，无条件推进。
  port.r.ready := True
  when(!RegNext(readHit)) { busCtrl.readRsp.setDECERR() }
  when(!RegNext(ar.last)) { busCtrl.readRsp.last := False }
  val result = Stream(Axi4R(io.axi.config))
  result.valid := Delay(port.r.valid, 2, init = False)
  result.id := Delay(port.r.id, 2)
  result.last := Delay(port.r.last, 2)
  result.resp := Delay(port.r.resp, 2)
  result.data := Mux(result.isDECERR(), B(0, 32 bits), driver.dr_read_data())
  // 空队列直通已寄存的 Q；背压时保存所有在途读，包括错误拍。
  io.axi.r << result.queueLowLatency(depth)

  // 工厂 B 寄存器与写引脚同拍装载，最早在宏执行写入的边沿握手。
  val error = RegInit(False)
  when(port.b.fire) { error := False }
  when(busCtrl.writeOccur && !writeHit) { error := True }
  when(error) { port.b.setDECERR() }
}
