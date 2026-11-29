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
