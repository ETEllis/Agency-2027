#include <jni.h>
#include "_cgo_export.h"

JNIEXPORT jstring JNICALL
Java_xyz_etellis_agency_studio_DeviceOffice_openNative(
    JNIEnv *env, jclass type, jstring directory, jstring master) {
    if (!directory || !master) return NULL;
    const char *folder = (*env)->GetStringUTFChars(env, directory, NULL);
    if (!folder) return NULL;
    const char *key = (*env)->GetStringUTFChars(env, master, NULL);
    char *reply = key ? AgencyStart((char *)folder, (char *)key) : NULL;
    if (key) (*env)->ReleaseStringUTFChars(env, master, key);
    (*env)->ReleaseStringUTFChars(env, directory, folder);
    if (!reply) return NULL;
    jstring result = (*env)->NewStringUTF(env, reply);
    AgencyRelease(reply);
    return result;
}
