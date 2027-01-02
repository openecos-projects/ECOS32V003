package CPU_TEST.peripheral.Flash
import spinal.core._
import spinal.lib._
import CPU_TEST.peripheral.Common.{Dio, QspiMaster}
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.misc._
import CPU_TEST.peripheral.PeripheralConfig

case class AxiFlashIo() extends Bundle{
  val dio = new Dio(4)
  val sck = new Dio(1)
  val csn = new Dio(1)
}

/** BOOT0 changes only in reset, when both serial clocks are held low. */
case class FlashClockMux() extends BlackBox {
  setBlackBoxName("CLKMX2X1_9TSVT")
  noIoPrefix()
  val io = new Bundle {
    val A, B, S = in Bool()
    val Y = out Bool()
  }
}

case class AxiFlash(FLASH_BASE:BigInt, FLASH_SIZE:BigInt, withIsp: Boolean = false, safeXip: Boolean = false) extends Component{
  noIoPrefix()
  val io = new Bundle{
    val axi =slave(Axi4(config = PeripheralConfig.Axi4Cfg))
    val dio = new AxiFlashIo()
    val isp = withIsp generate (in Bool())
    val ctrl = withIsp generate slave(spinal.lib.bus.amba4.axilite.AxiLite4(PeripheralConfig.Axi4LiteCfg))
  }

  val qspi = new QspiMaster()
  val isp = if (withIsp) io.isp else False
  io.dio.csn.oen:=1
  io.dio.sck.oen:=1
  qspi.io_i:=io.dio.dio.i
  val timing = if (!safeXip) None else Some(if (withIsp) Reg(Bits(9 bits)) init 1 else B(1, 9 bits))
  if (withIsp) {
    val service = new QspiMaster()
    service.io_i := io.dio.dio.i
    val programmer = FlashProgram(io.ctrl, service, isp, timing)
    val selectClock = FlashClockMux()
    selectClock.io.A := qspi.sclk
    selectClock.io.B := service.sclk
    selectClock.io.S := isp
    io.dio.sck.o := selectClock.io.Y.asBits
    io.dio.csn.o := Mux(isp, service.csn, qspi.csn).asBits
    io.dio.dio.oen := Mux(isp, service.io_en, qspi.io_en)
    io.dio.dio.o := Mux(isp, service.io_o, qspi.io_o)
  } else {
    io.dio.csn.o := qspi.csn.asBits
    io.dio.sck.o := qspi.sclk.asBits
    io.dio.dio.oen := qspi.io_en
    io.dio.dio.o := qspi.io_o
  }

  val mapping = SizeMapping(FLASH_BASE, FLASH_SIZE)
  val core = new FlashCore(qspi, !isp, timing)

  val read = new Area {
    // 同一份 AR 状态既展开突发，又保持当前读拍直到 R 握手。
    val ar = io.axi.ar
    val r = io.axi.r
    val valid = Reg(Bool()) init False
    val addr = Reg(cloneOf(ar.addr))
    val id = Reg(cloneOf(ar.id))
    val size = Reg(cloneOf(ar.size))
    val burst = Reg(cloneOf(ar.burst))
    val left = Reg(cloneOf(ar.len))
    val wrapLen = Reg(UInt(4 bits)) // AXI WRAP 仅允许 2/4/8/16 拍
    val mapped = mapping.hit(addr) && !isp && !core.initFailed && size <= 2 && burst =/= 3
    when(valid && mapped) {
      core.cr_read_req(addr - U(FLASH_BASE, 32 bits), size, r.ready)
    }
    r.valid := valid && (!mapped || core.cr_read_ready())
    r.data := Mux(mapped, core.cr_read_data(), B(0, 32 bits))
    r.id := id
    r.last := left === 0
    r.resp := (!mapped) ## False
    ar.ready := !valid || (r.fire && r.last)
    when(ar.fire) {
      valid := True
      addr := ar.addr
      id := ar.id
      size := ar.size
      burst := ar.burst
      left := ar.len
      wrapLen := ar.len(3 downto 0)
    }.elsewhen(r.fire) {
      valid := !r.last
      left := left - 1
      addr := Axi4.incr(addr, burst, wrapLen.resize(8), size, 4)
    }
  }

  val rejectWrite = new Area {
    // 只读窗口禁止写入。AW 只保存 ID，收到 WLAST 后应答一次。
    val aw = io.axi.aw
    val w = io.axi.w
    val b = io.axi.b
    val receiving = Reg(Bool()) init False
    val responding = Reg(Bool()) init False
    val id = Reg(cloneOf(aw.id))
    aw.ready := !receiving && !responding
    w.ready := receiving
    b.valid := responding
    b.id := id
    b.resp := B"10"
    when(aw.fire) { receiving := True; id := aw.id }
    when(w.fire && w.last) { receiving := False; responding := True }
    when(b.fire) { responding := False }
  }
}
