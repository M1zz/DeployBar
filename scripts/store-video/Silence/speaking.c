// 지금 스피커로 소리를 내보내는 프로세스 번호를 0.2초마다 한 줄로 적는다.
#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(void) {
    for (;;) {
        AudioObjectPropertyAddress list = { kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, 0 };
        UInt32 size = 0;
        if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &list, 0, NULL, &size) == noErr && size) {
            AudioObjectID *ids = malloc(size);
            if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &list, 0, NULL, &size, ids) == noErr)
                for (UInt32 i = 0; i < size / sizeof(*ids); i++) {
                    UInt32 on = 0, n = sizeof on; pid_t pid = 0; UInt32 m = sizeof pid;
                    AudioObjectPropertyAddress run = { kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal, 0 };
                    AudioObjectPropertyAddress who = { kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal, 0 };
                    if (AudioObjectGetPropertyData(ids[i], &run, 0, NULL, &n, &on) == noErr && on &&
                        AudioObjectGetPropertyData(ids[i], &who, 0, NULL, &m, &pid) == noErr) printf("%d ", pid);
                }
            free(ids);
        }
        printf("\n"); fflush(stdout); usleep(200000);
    }
}
