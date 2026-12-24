package CPU_TEST.peripheral.Psram

import CPU_TEST.peripheral.Common.QspiMaster
import spinal.core._

trait PsramCoreApi {
  /** 相对窗口的字节地址，size 为 AXI 编码。请求保持到数据就绪且 ready 为真。 */
  def cr_read_req(addr: UInt, size: UInt, ready: Bool): Unit
  def cr_read_ready(): Bool
  def cr_read_data(): Bits

  /** 请求保持到 cr_write_ready；部分字可合并，整字须由 PHY 实际接收。 */
  def cr_write_req(addr: UInt, data: Bits, strb: Bits): Unit
  def cr_write_ready(): Bool
}

/** 单字读缓存、顺序预取和写合并。Bus 持有未握手的请求，Core 不复制请求载荷。 */
case class PsramCore(Qspi: QspiMaster, addrWidth: Int) extends Area with PsramCoreApi {
  require(addrWidth >= 3 && addrWidth <= 24)
  private val driver = new PsramDriver(Qspi)
  private val tagWidth = addrWidth - 2
  private val rValid = Bool()
  private val rAddr = UInt(addrWidth bits)
  private val rSize = UInt(3 bits)
  private val rReady = Bool()
  private val wValid = Bool()
  private val wTag = UInt(tagWidth bits)
  private val wData = Bits(32 bits)
  private val wStrb = Bits(4 bits)
  rValid := False
  rAddr := 0
  rSize := 0
  rReady := False
  wValid := False
  wTag := 0
  wData := 0
  wStrb := 0

  override def cr_read_req(addr: UInt, size: UInt, ready: Bool): Unit = {
    rValid := True
    rAddr := addr.resized
    rSize := size.resized
    rReady := ready
  }
  override def cr_write_req(addr: UInt, data: Bits, strb: Bits): Unit = {
    wValid := True
    wTag := addr(addrWidth - 1 downto 2)
    wData := data
    wStrb := strb
  }

  // 三种用途互斥：读缓存字、部分写所在字、整字流下一次可续写的字。
  private val tag = Reg(UInt(tagWidth bits)) init 0
  private val cacheValid = Reg(Bool()) init False
  private val appendValid = Reg(Bool()) init False
  private val readWord = Reg(Bits(32 bits)) init 0
  private val bufData = Reg(Bits(32 bits)) init 0
  private val bufStrb = Reg(Bits(4 bits)) init 0
  private val buffered = bufStrb.orR

  // 已发出的命令先完成。读写同时到来时先服务一笔写，再给等待读的请求让路。
  private val reading = Reg(Bool()) init False
  private val writing = Reg(Bool()) init False
  private val held = Reg(Bool()) init False
  private val readTurn = Reg(Bool()) init False
  private val wantRead = rValid && !held
  private val wantWrite = wValid && wStrb.orR && driver.dr_init_done()
  private val selectRead = wantRead && (reading || readTurn || !wantWrite)
  private val selectWrite = wantWrite && !selectRead
  private val writeAck = Bool()
  writeAck := wValid && !wStrb.orR
  override def cr_write_ready(): Bool = writeAck

  // 读命中直接返回。首次返回就保存读值，使 R 背压期间的写可以复用 tag，
  // 但不能改变已经呈现给 Bus 的数据，也不能重复消费预取。
  private val rTag = rAddr(addrWidth - 1 downto 2)
  private val fitsWord = rSize === 0 ||
    Mux(rSize === 1, rAddr(1 downto 0) =/= 3, rAddr(1 downto 0) === 0)
  private val lookup = selectRead && !buffered
  private val hit = lookup && cacheValid && fitsWord && rTag === tag
  private val next = cacheValid && fitsWord && !tag.andR && rTag === tag + 1 && driver.dr_read_active()
  private val take = lookup && (reading || next) && driver.dr_read_valid()
  private val result = Bits(32 bits)
  result := readWord
  when(lookup && !hit && !reading && !next) {
    driver.dr_read_req((rTag ## B"00").asUInt)
    when(driver.dr_cmd_ready()) {
      reading := True
      cacheValid := False
      appendValid := False
    }
  }
  when(take) {
    result := driver.dr_read_data(!wantWrite && !rTag.andR)
    readWord := result
    tag := rTag
    cacheValid := True
    reading := False
  }
  when(hit || take) { readTurn := False }
  held := (held || hit || take) && !rReady
  override def cr_read_ready(): Bool = rValid && (held || hit || take)
  override def cr_read_data(): Bits = result

  // 已接收的 lane 存在 bufData 中；当前拍只在组合路径覆盖对应字节。
  private val merged = Bits(32 bits)
  for (i <- 0 until 4) {
    val lane = 8 * i + 7 downto 8 * i
    merged(lane) := Mux(wStrb(i), wData(lane), bufData(lane))
  }
  private val idle = Reg(UInt(7 bits)) init 0
  private val same = wTag === tag
  private val flush = buffered && (idle.andR || selectRead || (selectWrite && !same))
  private val merge = selectWrite && !flush
  private val full = merge && (bufStrb | wStrb).andR
  private val append = driver.dr_write_active() && appendValid && same
  when(!buffered || merge) {
    idle := 0
  }.elsewhen(flush) {
    // 饱和后锁住待刷出的字节，直到所有连续段均已提交。
    idle := 127
  }.otherwise {
    idle := idle + 1
  }
  when(merge) {
    cacheValid := False
    when(!full) {
      bufData := merged
      bufStrb := bufStrb | wStrb
      tag := wTag
      appendValid := append
      writeAck := True
    }
  }

  // lane k 对应线上的字节偏移 3-k。只解码首个连续段；发送后清除该段，
  // 余下的非连续字节自动走第二帧，无需另一套数据和状态寄存器。
  private val offset = UInt(2 bits)
  private val length = UInt(2 bits)
  private val payload = Bits(24 bits)
  private val remaining = Bits(4 bits)
  offset := 0
  length := 0
  payload := 0
  remaining := 0
  switch(bufStrb) {
    for (mask <- 1 until 15) {
      val start = (0 until 4).indexWhere(i => (mask & (8 >> i)) != 0)
      val count = (start until 4).takeWhile(i => (mask & (8 >> i)) != 0).size
      val low = 4 - start - count
      is(B(mask, 4 bits)) {
        offset := start
        length := count
        payload := bufData(8 * (4 - start) - 1 downto 8 * low).resize(24)
        remaining := B(mask & ((1 << low) - 1), 4 bits)
      }
    }
  }

  // 部分写始终重新寻址；整字匹配预期地址即可在旧帧末沿接力。
  // tCEM 不足时 Driver 不再 ready，待旧帧退出后请求保持不变、重新寻址。
  when(flush || full) {
    when(!writing && !(full && append)) {
      val address = Mux(flush, tag ## offset, wTag ## B"00")
      driver.dr_write_req(address.asUInt)
      when(driver.dr_cmd_ready()) { writing := True }
    }.elsewhen(driver.dr_write_ready()) {
      writing := False
      when(full) {
        driver.dr_write_data(merged)
        bufStrb := 0
        tag := wTag + 1
        appendValid := !wTag.andR
        writeAck := True
      }.otherwise {
        switch(length) {
          is(1) { driver.dr_write_data(payload(7 downto 0)) }
          is(2) { driver.dr_write_data(payload(15 downto 0)) }
          is(3) { driver.dr_write_data(payload) }
        }
        bufStrb := remaining
        appendValid := False
      }
    }
  }
  when(writeAck && wantWrite && wantRead) { readTurn := True }
}
