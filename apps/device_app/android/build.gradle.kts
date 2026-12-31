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

// Use the NDK that is actually installed in this build environment.
subprojects {
    val configureNdk: (Project) -> Unit = { p ->
        val androidExt = p.extensions.findByName("android")
        if (androidExt != null) {
            val ndkSetter = androidExt.javaClass.methods.firstOrNull { it.name == "setNdkVersion" }
            if (ndkSetter != null && ndkSetter.parameterCount == 1) {
                try {
                    ndkSetter.invoke(androidExt, "27.2.12479018")
                } catch (_: Exception) {
                }
            }
            val sdkSetter = androidExt.javaClass.methods.firstOrNull { it.name == "setCompileSdk" }
            if (sdkSetter != null && sdkSetter.parameterCount == 1) {
                try {
                    sdkSetter.invoke(androidExt, 36)
                } catch (_: Exception) {
                }
            }
        }
    }
    if (state.executed) {
        configureNdk(this)
    } else {
        afterEvaluate { configureNdk(this) }
    }
}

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
