# mobile_scanner uses Google ML Kit barcode scanning. ML Kit discovers its
# components (BarcodeRegistrar, VisionCommonRegistrar, ...) by string class
# name via the MlKitComponentDiscoveryService entries in the merged manifest.
# R8 has no static reference to those classes, so without these keeps it
# renames/strips them and the scanner fails to initialize at runtime with
# "Camera unavailable (genericError)" in release builds only.
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_common.** { *; }
-keep class com.google.android.gms.internal.mlkit_common.** { *; }
-keep class com.google.android.gms.vision.** { *; }
-dontwarn com.google.mlkit.**

# The mobile_scanner plugin itself.
-keep class dev.steenbakker.mobile_scanner.** { *; }

# flutter_local_notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class androidx.core.app.NotificationCompat** { *; }

# The notification plugin restores scheduled reminders with Gson TypeToken.
# Keep both ends of its generic signature in R8 full mode, including the base
# class, so the boot/update receiver can deserialize reminders without crashing.
-keepattributes Signature
-keep,allowobfuscation class com.google.gson.reflect.TypeToken
-keep,allowobfuscation class * extends com.google.gson.reflect.TypeToken

# Room creates WorkManager's generated database through reflection during
# AndroidX Startup, before Flutter runs. R8 full mode can remove the no-argument
# constructor even when Room's consumer rules retain the database class.
# Without this, release launches fail with:
# NoSuchMethodException: androidx.work.impl.WorkDatabase_Impl.<init> []
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
