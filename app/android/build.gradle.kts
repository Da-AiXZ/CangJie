allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

val hasNonAsciiBuildPath = newBuildDir.asFile.absolutePath.any { it.code > 127 }
val projectPathHash = Integer.toHexString(newBuildDir.asFile.absolutePath.hashCode())
val asciiSubprojectRoot = java.io.File(
    gradle.gradleUserHomeDir,
    "subproject-builds/cangjie-$projectPathHash",
)

subprojects {
    if (hasNonAsciiBuildPath && project.name != "app") {
        // CMake 3.22 on Windows uses CP_ACP (GBK) while AGP parses UTF-8 JSON; keep external native builds in an ASCII dir.
        project.layout.buildDirectory.set(java.io.File(asciiSubprojectRoot, project.name))
    } else {
        val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
        project.layout.buildDirectory.value(newSubprojectBuildDir)
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
