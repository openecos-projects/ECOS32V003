package CPU_TEST.SysConfig

import java.io.File
import java.io.IOException
import spinal.core._

object Sys {
  private def projectRootFrom(propertyName: String): Option[File] =
    scala.sys.props
      .get(propertyName)
      .filter(_.nonEmpty)
      .map(path => new File(path).getCanonicalFile)
      .filter(root => new File(root, "Peripheral/spinal/build.sbt").isFile)

  val projectRoot = projectRootFrom("spinal.project.root")
    .orElse(projectRootFrom("user.dir"))
    .getOrElse {
      throw new IllegalStateException(
        "Cannot locate the hardware project root. Run this generator through its SBT/Bloop target."
      )
    }
  val simWorkspaceRoot = new File(projectRoot, "simWorkspace")

  def simWorkspace(name: String): File = new File(simWorkspaceRoot, name)

  val spinalConfig = SpinalConfig(
    defaultConfigForClockDomains = ClockDomainConfig(
      clockEdge = RISING,
      resetKind = ASYNC,
      resetActiveLevel = LOW
    ),
    defaultClockDomainFrequency = FixedFrequency(50 MHz),
    targetDirectory = new File(projectRoot, "verilog").getPath,
    headerWithRepoHash = false,
    nameWhenByFile = true
  )

  def openWave(compiledPath: File, workspace: File): Unit = {
    val waveSaveFile = new File(workspace, "gtksave/save.gtkw")
    val waveFile = Seq("wave.vcd", "wave.fst")
      .map(name => new File(new File(compiledPath, "test"), name))
      .find(_.exists())
      .getOrElse(new File(new File(compiledPath, "test"), "wave.vcd"))

    waveSaveFile.getParentFile.mkdirs()
    if (!waveFile.exists()) {
      throw new IOException(s"Wave file not found: ${waveFile.getAbsolutePath}")
    }

    val command =
      if (waveSaveFile.exists()) {
        Array("gtkwave", waveFile.getAbsolutePath, waveSaveFile.getAbsolutePath)
      } else {
        Array("gtkwave", waveFile.getAbsolutePath)
      }

    new ProcessBuilder(command: _*)
      .redirectError(ProcessBuilder.Redirect.INHERIT)
      .redirectOutput(ProcessBuilder.Redirect.INHERIT)
      .start()
      .waitFor()
  }
}
