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

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Some plugins (e.g. file_picker) still pin an older compileSdk than a
    // transitive dependency (flutter_plugin_android_lifecycle) demands. Force
    // every Android library subproject up to compileSdk 36. Reflection is used
    // so the root build script doesn't need AGP types on its classpath.
    // Register this BEFORE evaluationDependsOn below (which triggers evaluation).
    if (!state.executed) {
        afterEvaluate {
            val androidExt = project.extensions.findByName("android")
            if (androidExt != null) {
                try {
                    androidExt.javaClass
                        .getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                        .invoke(androidExt, 36)
                } catch (_: Exception) {
                    // Not an Android library or method unavailable — ignore.
                }
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
