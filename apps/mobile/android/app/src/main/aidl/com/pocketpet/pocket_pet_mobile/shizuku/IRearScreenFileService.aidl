package com.pocketpet.pocket_pet_mobile.shizuku;

interface IRearScreenFileService {
    void destroy() = 16777114;
    String inspectSlotsJson(String backupDirPath) = 1;
    String patchSlotJson(String slotId, String stagingDirPath, String backupDirPath) = 2;
    String restoreSlotJson(String slotId, String backupDirPath) = 3;
}
