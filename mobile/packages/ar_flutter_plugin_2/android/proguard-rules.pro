# Consumer rules for the hand tracking dependency (com.google.mediapipe:tasks-vision).
# MediaPipe calls into Java from native code and parses its protobuf options by
# reflection, so R8 must not strip or rename them.
-keep class com.google.mediapipe.** { *; }
-keep class com.google.protobuf.** { *; }
# tasks-vision drags in the AutoValue annotation processor, which references
# javax.lang.model classes that do not exist on Android. They are never loaded.
-dontwarn javax.lang.model.**
-dontwarn autovalue.shaded.**
-dontwarn com.google.auto.value.**
# Profiler and graph template protos are referenced by MediaPipe's Java API but
# not shipped in tasks-vision; the hand landmarker never uses them.
-dontwarn com.google.mediapipe.proto.**
# MediaPipe logs through Flogger, which finds its caller by walking the stack
# for the logger class by name. If R8 renames Flogger, Graph's static init
# fails with "no caller found on the stack" and the app crashes.
-keep class com.google.common.flogger.** { *; }
-keepnames class com.google.common.flogger.** { *; }
