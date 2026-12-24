ThisBuild / scalaVersion := "2.13.14"

name := "ecos32v003-spinal"
val spinalVersion = "1.15.0"

libraryDependencies ++= Seq(
  "com.github.spinalhdl" %% "spinalhdl-core" % spinalVersion,
  "com.github.spinalhdl" %% "spinalhdl-lib" % spinalVersion,
  compilerPlugin("com.github.spinalhdl" %% "spinalhdl-idsl-plugin" % spinalVersion)
)

// This project lives inside spinal/; never scan project/ or target/ for HDL sources.
Compile / unmanagedSourceDirectories := {
  val root = baseDirectory.value
  Seq(root / "BlackBox", root / "Peripheral", root / "Soc")
}
Compile / unmanagedSources ++= (baseDirectory.value * "*.scala").get

Compile / run / fork := true
Compile / run / javaOptions += s"-Dspinal.project.root=${baseDirectory.value.getParentFile.getCanonicalPath}"
