# flutter_gemma (on-device goal model) uses MediaPipe LLM inference, which loads
# classes and protobufs by reflection: keep them from R8.
-dontwarn com.google.mediapipe.proto.**
-keep class com.google.mediapipe.** { *; }
-keep class com.google.protobuf.** { *; }
