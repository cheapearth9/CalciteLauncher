import java.io.*;
import java.nio.file.*;
import java.util.jar.*;
import java.util.zip.ZipEntry;
import jdk.internal.org.objectweb.asm.*;

/**
 * Build-time fix for the LWJGL 2 compatibility layer: its pollMouse never
 * reports the scroll wheel, so Mouse.getDWheel() is always 0 (LiquidBounce's
 * ClickGUI and many mod menus use it). Rewrites one class inside lwjgl.jar.
 * Usage: java PatchWheel in.jar out.jar  (JDK 8)
 */
public class PatchWheel implements Opcodes {
    static final String TARGET = "org/lwjgl/input/GLFWInputImplementation";
    static final String FIELD = "calciteWheel";
    static int patched;

    public static void main(String[] args) throws IOException {
        try (JarFile in = new JarFile(args[0]);
             JarOutputStream out = new JarOutputStream(Files.newOutputStream(Paths.get(args[1])))) {
            for (JarEntry entry : java.util.Collections.list(in.entries())) {
                byte[] data;
                try (InputStream is = in.getInputStream(entry)) {
                    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                    byte[] buffer = new byte[8192];
                    for (int n; (n = is.read(buffer)) > 0;) bytes.write(buffer, 0, n);
                    data = bytes.toByteArray();
                }
                if (entry.getName().equals(TARGET + ".class")) data = patch(data);
                out.putNextEntry(new ZipEntry(entry.getName()));
                out.write(data);
                out.closeEntry();
            }
        }
        if (patched != 2) throw new IllegalStateException("patched " + patched + " of 2 methods");
        System.out.println("patched scroll wheel into " + args[1]);
    }

    static byte[] patch(byte[] original) {
        ClassReader reader = new ClassReader(original);
        ClassWriter writer = new ClassWriter(reader, ClassWriter.COMPUTE_MAXS);
        reader.accept(new ClassVisitor(ASM5, writer) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
                MethodVisitor mv = super.visitMethod(access, name, desc, sig, ex);
                if (name.equals("putMouseEventWithCoords") && desc.equals("(BBIIIJ)V")) {
                    patched++;
                    return new MethodVisitor(ASM5, mv) {
                        @Override
                        public void visitCode() {
                            super.visitCode();
                            // calciteWheel += dwheel (local 5)
                            super.visitFieldInsn(GETSTATIC, TARGET, FIELD, "I");
                            super.visitVarInsn(ILOAD, 5);
                            super.visitInsn(IADD);
                            super.visitFieldInsn(PUTSTATIC, TARGET, FIELD, "I");
                        }
                    };
                }
                if (name.equals("pollMouse") && desc.equals("(Ljava/nio/IntBuffer;Ljava/nio/ByteBuffer;)V")) {
                    patched++;
                    return new MethodVisitor(ASM5, mv) {
                        @Override
                        public void visitInsn(int opcode) {
                            if (opcode == RETURN) {
                                // coords.put(2, calciteWheel); calciteWheel = 0
                                super.visitVarInsn(ALOAD, 1);
                                super.visitInsn(ICONST_2);
                                super.visitFieldInsn(GETSTATIC, TARGET, FIELD, "I");
                                super.visitMethodInsn(INVOKEVIRTUAL, "java/nio/IntBuffer", "put",
                                        "(II)Ljava/nio/IntBuffer;", false);
                                super.visitInsn(POP);
                                super.visitInsn(ICONST_0);
                                super.visitFieldInsn(PUTSTATIC, TARGET, FIELD, "I");
                            }
                            super.visitInsn(opcode);
                        }
                    };
                }
                return mv;
            }

            @Override
            public void visitEnd() {
                super.visitField(ACC_PRIVATE | ACC_STATIC, FIELD, "I", null, null).visitEnd();
                super.visitEnd();
            }
        }, 0);
        return writer.toByteArray();
    }
}
