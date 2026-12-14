import java.util.Properties

plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

val flutterSdk = providers.gradleProperty("flutterlookin.flutterSdk").orNull
    ?: Properties().apply {
        rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
    }.getProperty("flutter.sdk") ?: System.getenv("FLUTTER_ROOT")
    ?: error("Set flutterlookin.flutterSdk or FLUTTER_ROOT")

// Share the browser UI with the Dart server without packaging a second copy in source.
val panelSource = file("../lib/src/panel.dart")
val panelDir = layout.buildDirectory.dir("generated/panel")
val generatePanel by tasks.registering {
    inputs.file(panelSource)
    outputs.dir(panelDir)
    doLast {
        val html = panelSource.readText().substringAfter("r'''").substringBeforeLast("'''")
        require(html.contains("</html>"))
        panelDir.get().file("flutterlookin/index.html").asFile.apply {
            parentFile.mkdirs()
            writeText(html)
        }
    }
}

android {
    namespace = "dev.flutterlookin"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets["debug"].assets.srcDir(panelDir)
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
tasks.named("preBuild") { dependsOn(generatePanel) }

dependencies {
    compileOnly(files("$flutterSdk/bin/cache/artifacts/engine/android-arm64/flutter.jar"))
    debugImplementation("org.java-websocket:Java-WebSocket:1.5.7")
    debugImplementation("org.nanohttpd:nanohttpd:2.3.1")
}

