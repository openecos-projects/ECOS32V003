package CPU_TEST

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Uart.AxiLiteUart

// Standalone compact UART. Use CPU_TEST.Soc.GenerateSoc for the complete SoC.
object MyTopLevelApp extends App {
  Sys.spinalConfig.generateVerilog(new AxiLiteUart(0x00)).printPruned()
}
