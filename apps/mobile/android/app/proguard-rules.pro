# 保留 Shizuku UserService（由 app_process 反射构造）及 AIDL / 背屏打包核心
-keep class com.pocketpet.pocket_pet_mobile.shizuku.** { *; }
-keepclassmembers class com.pocketpet.pocket_pet_mobile.shizuku.** {
    public <init>(...);
    *;
}
-keep class com.pocketpet.pocket_pet_mobile.RearScreenZipBuilder { *; }
-keep class rikka.shizuku.** { *; }
