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
}

subprojects {
    plugins.withId("com.android.library") {
        dependencies {
            add("implementation", "androidx.concurrent:concurrent-futures:1.2.0")
        }
    }

    plugins.withId("com.android.application") {
        extensions.configure(com.android.build.gradle.AppExtension::class.java) {
            applicationVariants.configureEach {
                val variant = this
                val appName = "NOOK" // 可依需求修改為想要的 APK 前綴名稱
                val verName = variant.versionName ?: "1.0.0"
                val buildTypeName = variant.buildType.name
                val targetFileName = "$appName-v$verName-$buildTypeName.apk"

                variant.assembleProvider.configure {
                    doLast {
                        variant.outputs.forEach { output ->
                            val apkFile = output.outputFile
                            if (apkFile.exists()) {
                                val destDir = File(
                                    rootProject.layout.buildDirectory.get().asFile,
                                    "app/outputs/flutter-apk"
                                )
                                destDir.mkdirs()
                                apkFile.copyTo(
                                    File(destDir, targetFileName),
                                    overwrite = true
                                )
                            }
                        }
                    }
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