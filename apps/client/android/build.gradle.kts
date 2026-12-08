allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Several transitive Flutter plugins still declare compileSdk 34 while newer
// dependencies (flutter_plugin_android_lifecycle, iroh_flutter) require 36.
// Align every Android library module with the app's compileSdk.
val gitchatCompileSdk = 36
subprojects {
    afterEvaluate {
        extensions.findByType(com.android.build.gradle.LibraryExtension::class.java)
            ?.compileSdk = gitchatCompileSdk
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
