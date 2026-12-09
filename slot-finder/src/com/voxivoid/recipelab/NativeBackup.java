package com.voxivoid.recipelab;

/**
 * JNI binding to the camera settings store, reusing Recipe Lab's librecipelab.so (MIT, see lib/RECIPE-LAB-LICENSE.txt).
 * The class name must stay com.voxivoid.recipelab.NativeBackup: the library's JNI symbols are bound to it.
 * The slot finder only ever calls read() and attr().
 */
public class NativeBackup {
    static { System.loadLibrary("recipelab"); }

    public static native byte[] read(int id) throws NativeException;
    public static native int attr(int id) throws NativeException;
}
