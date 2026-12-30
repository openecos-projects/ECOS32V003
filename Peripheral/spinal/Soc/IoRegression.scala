package CPU_TEST.Soc

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Gpio.AxiLite4Gpio
import CPU_TEST.peripheral.Mux.{AxiLite4Mux,MuxConfig}
import CPU_TEST.peripheral.Uart.AxiLite4Uart
import CPU_TEST.peripheral.Spi.AxiLite4Spi
import CPU_TEST.peripheral.I2c.AxiLite4I2c
import spinal.core._

/** Independent AXI4-Lite cuts. Match the SoC's 16 pads, route IDs and DMA features. */
object IoRegression extends App {
  for (mhz <- Seq(50, 80, 100)) {
    val cfg = Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"target/io/$mhz")
    cfg.generateVerilog(AxiLite4Gpio(0, 16, withEvents = true))
    cfg.generateVerilog(AxiLite4Mux(0, MuxConfig(pinCount = 16, functionCount = 45,
      reservedOutput = Some(32), disconnectedHigh = Set(23, 28, 30))))
    cfg.generateVerilog(AxiLite4Uart(0))
    cfg.generateVerilog(AxiLite4Spi(0, withDmaAbort = true))
    cfg.generateVerilog(AxiLite4I2c(0))
  }
}
