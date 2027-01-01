import com.android.build.api.variant.LibraryAndroidComponentsExtension

allprojects {
    repositories {
        google()
        // The large Robolectric runtime repeatedly hits Maven Central's
        // download limit on hosted CI. Keep the same verified POM and JAR.
        maven {
            url = uri("https://maven-central.storage-download.googleapis.com/maven2/")
            content { includeVersion("org.robolectric", "nativeruntime-dist-compat", "1.0.20") }
        }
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
}
subprojects {
    project.evaluationDependsOn(":app")
}

subprojects {
    if (name == "jni") {
        pluginManager.withPlugin("com.android.library") {
            extensions.configure<LibraryAndroidComponentsExtension> {
                // The preferences JNI plugin inherits Flutter's older NDK by
                // default. Keep its native build on Voidline's pinned toolchain.
                finalizeDsl {
                    it.ndkVersion = "30.0.16248370"
                    it.externalNativeBuild.cmake.version = "4.4.5"
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
