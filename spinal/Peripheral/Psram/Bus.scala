package CPU_TEST.peripheral.Psram

import CPU_TEST.peripheral.Common.{Dio, QspiMaster}
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.misc.SizeMapping

case class AxiPsramIo() extends Bundle {
  val dio = new Dio(4)
  val sck = new Dio(1)
  val csn = new Dio(1)
}

case class AxiPsram(PSRAM_BASE: BigInt, PSRAM_SIZE: BigInt) extends Component {
  require(PSRAM_BASE % 4 == 0 && PSRAM_SIZE > 0 && PSRAM_SIZE <= (1 << 24))
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(Axi4(config = PeripheralConfig.Axi4Cfg))
    val dio = new AxiPsramIo()
  }

  val qspi = new QspiMaster()
  io.dio.csn.oen := 1
  io.dio.csn.o := qspi.csn.asBits
  io.dio.sck.oen := 1
  io.dio.sck.o := qspi.sclk.asBits
  io.dio.dio.oen := qspi.io_en
  io.dio.dio.o := qspi.io_o
  qspi.io_i := io.dio.dio.i

  val mapping = SizeMapping(PSRAM_BASE, PSRAM_SIZE)
  val core = new PsramCore(qspi, Math.max(3, log2Up(PSRAM_SIZE)))
  val busCtrl = new Axi4SlaveFactory(io.axi)

  // readDataStage 在 R 握手前保持当前拍，保留字节偏移和访问宽度。
  busCtrl.readPrimitive(core.cr_read_data(), mapping, 0, null)
  busCtrl.onReadPrimitive(mapping, haltSensitive = false, null) {
    val addr = busCtrl.readDataStage.addr - U(PSRAM_BASE, 32 bits)
    core.cr_read_req(addr, busCtrl.readDataStage.size, io.axi.r.ready)
    when(!core.cr_read_ready()) { busCtrl.readHalt() }
  }

  // AW/W 联合有效时两者均保持到握手。最后一拍须先有 B 响应槽，
  // 否则不能让 Core 消费这个请求，尤其不能重复向 PHY 提交整字。
  busCtrl.onWritePrimitive(mapping, haltSensitive = false, null) {
    when(!busCtrl.writeDataLast || busCtrl.writeRsp.ready) {
      val addr = busCtrl.writeAddress() - U(PSRAM_BASE, 32 bits)
      core.cr_write_req(addr, io.axi.w.data, io.axi.w.strb)
    }
    when(!core.cr_write_ready()) { busCtrl.writeHalt() }
  }
}
