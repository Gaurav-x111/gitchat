allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Several transitive Flutter plugins still declare compileSdk 34 while newer
// dependencies (flutter_plugin_android_lifecycle, iroh_flutter) require 36,
// and Firebase BOM 35.2.0's androidx.core 1.19.0 requires 37.
// Align every Android library module with the app's compileSdk.
val gitchatCompileSdk = 37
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
    if (name == "camera_android_camerax") {
        plugins.withId("com.android.library") {
            dependencies.add("compileOnly", "androidx.concurrent:concurrent-futures:1.2.0")
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
