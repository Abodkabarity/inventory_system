# mobile_scanner 7.2.0 only keeps com.google.mlkit.*. That misses nested
# packages and R8 removes the reflectively-created BarcodeRegistrar constructor.
# Match the scanner's upstream ML Kit protection while retaining R8 elsewhere.
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
