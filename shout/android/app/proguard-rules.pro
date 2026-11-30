# Release builds are not minified (see build.gradle.kts). Rules kept for when they are.
-keepclassmembers class com.example.shout.ui.space.ShoutBridge {
    @android.webkit.JavascriptInterface <methods>;
}
-keepattributes *Annotation*, InnerClasses
-keep,includedescriptorclasses class com.example.shout.**$$serializer { *; }
-keepclassmembers class com.example.shout.** { *** Companion; }
