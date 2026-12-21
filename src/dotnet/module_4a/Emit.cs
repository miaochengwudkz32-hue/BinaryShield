using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using AsmResolver;
using AsmResolver.DotNet;
using AsmResolver.DotNet.Code.Cil;
using AsmResolver.PE.DotNet.Cil;
using AsmResolver.PE.DotNet.Metadata.Tables;
using AsmResolver.DotNet.Signatures;
using BsVm.Format;
using BsVm.Runtime;

namespace BsVm.Rewriter
{
    /// One pass of the writer (spec section 5 step 7, section 8.2). Each pass starts from a fresh read of the input.
    internal static class Emit
    {
        public const string HolderTypeName = "BsVmRefs";
        public const string HolderMethodName = "Refs";

        /// Writes the rewritten assembly to output. tokens == null on pass 1 (token values are placeholders).
        /// Returns the registry of references, in holder order.
        public static RefRegistry WritePass(string input, string output, int[] selected, uint[] tokens)
        {
            ModuleDefinition mod = ModuleDefinition.FromFile(input);
            List<MethodEntry> entries = Analysis.Enumerate(mod);

            List<CompiledMethod> cms = new List<CompiledMethod>();
            for (int k = 0; k < selected.Length; k++)
            {
                cms.Add(Compiler.Compile(entries[selected[k]].Method, k, mod));
            }

            RefRegistry reg = new RefRegistry();
            List<byte[]> blobs = new List<byte[]>();
            foreach (CompiledMethod cm in cms)
            {
                blobs.Add(BlobEncoder.Encode(cm, reg, g => tokens == null ? 0u : tokens[g]));
            }

            IMethodDescriptor execute = mod.DefaultImporter.ImportMethod(typeof(Vm).GetMethod("Execute"));
            ITypeDefOrRef objectType = mod.DefaultImporter.ImportType(typeof(object));
            foreach (CompiledMethod cm in cms)
            {
                ReplaceBody(mod, cm, execute, objectType);
            }

            AddHolder(mod, reg);
            AddResource(mod, blobs);
            mod.Write(output);
            return reg;
        }

        /// Stub body (spec 8.5, amended: the owner type handle is passed first, see spec section 15.1):
        ///   ldtoken <declaring type>; ldc.i4 id; ldc.i4 argc; newarr object;
        ///   for each argument: dup; ldc.i4 j; ldarg j; [box T]; stelem.ref
        ///   call Vm.Execute(RuntimeTypeHandle, int32, object[]); unbox.any ret | pop; ret
        private static void ReplaceBody(ModuleDefinition mod, CompiledMethod cm, IMethodDescriptor execute, ITypeDefOrRef objectType)
        {
            MethodDefinition m = cm.Method;
            bool hasThis = m.Signature.HasThis;
            int argc = cm.ArgTypes.Length;

            CilMethodBody body = new CilMethodBody();
            CilInstructionCollection ins = body.Instructions;
            ins.Add(CilOpCodes.Ldtoken, m.DeclaringType);
            ins.Add(CilOpCodes.Ldc_I4, cm.Id);
            ins.Add(CilOpCodes.Ldc_I4, argc);
            ins.Add(CilOpCodes.Newarr, objectType);
            for (int j = 0; j < argc; j++)
            {
                ins.Add(CilOpCodes.Dup);
                ins.Add(CilOpCodes.Ldc_I4, j);
                EmitLdarg(ins, m, j, hasThis);
                bool isValue = (hasThis && j == 0) ? false : IsValueArg(m, j - (hasThis ? 1 : 0));
                if (isValue) ins.Add(CilOpCodes.Box, cm.ArgTypes[j]);
                ins.Add(CilOpCodes.Stelem_Ref);
            }
            ins.Add(CilOpCodes.Call, execute);
            if (cm.HasReturn) ins.Add(CilOpCodes.Unbox_Any, cm.RetType);
            else ins.Add(CilOpCodes.Pop);
            ins.Add(CilOpCodes.Ret);
            body.MaxStack = 8;
            m.CilMethodBody = body;
        }

        private static void EmitLdarg(CilInstructionCollection ins, MethodDefinition m, int j, bool hasThis)
        {
            switch (j)
            {
                case 0: ins.Add(CilOpCodes.Ldarg_0); return;
                case 1: ins.Add(CilOpCodes.Ldarg_1); return;
                case 2: ins.Add(CilOpCodes.Ldarg_2); return;
                case 3: ins.Add(CilOpCodes.Ldarg_3); return;
            }
            int explicitIndex = j - (hasThis ? 1 : 0);
            ins.Add(CilOpCodes.Ldarg_S, m.Parameters[explicitIndex]);
        }

        private static bool IsValueArg(MethodDefinition m, int explicitIndex)
        {
            return Types.IsValueType(m.Signature.ParameterTypes[explicitIndex]);
        }

        /// Holder type: one static method whose body is `ldtoken X; pop` for every reference. This keeps the
        /// referenced members in the output metadata so that their tokens can be read back (spec 8.2, two passes).
        private static void AddHolder(ModuleDefinition mod, RefRegistry reg)
        {
            TypeDefinition holder = new TypeDefinition(string.Empty, HolderTypeName,
                TypeAttributes.Public | TypeAttributes.Abstract | TypeAttributes.Sealed | TypeAttributes.Class,
                mod.DefaultImporter.ImportType(typeof(object)));
            MethodDefinition refs = new MethodDefinition(HolderMethodName,
                MethodAttributes.Public | MethodAttributes.Static,
                MethodSignature.CreateStatic(mod.CorLibTypeFactory.Void));
            CilMethodBody body = new CilMethodBody();
            foreach (object o in reg.Objects)
            {
                body.Instructions.Add(CilOpCodes.Ldtoken, (IMetadataMember)o);
                body.Instructions.Add(CilOpCodes.Pop);
            }
            body.Instructions.Add(CilOpCodes.Ret);
            body.MaxStack = 1;
            refs.CilMethodBody = body;
            holder.Methods.Add(refs);
            mod.TopLevelTypes.Add(holder);
        }

        /// Resource "BsVm.Blobs.bin": "BSVX", count u32, count x {methodId u32, offset u32, length u32}, blobs.
        private static void AddResource(ModuleDefinition mod, List<byte[]> blobs)
        {
            int count = blobs.Count;
            long offset = 8 + 12L * count;
            MemoryStream ms = new MemoryStream();
            ms.Write(VmFormat.IndexMagic, 0, 4);
            WriteU32(ms, (uint)count);
            for (int i = 0; i < count; i++)
            {
                WriteU32(ms, (uint)i);
                WriteU32(ms, (uint)offset);
                WriteU32(ms, (uint)blobs[i].Length);
                offset += blobs[i].Length;
            }
            foreach (byte[] b in blobs) ms.Write(b, 0, b.Length);
            mod.Resources.Add(new ManifestResource(VmFormat.BlobResourceName, ManifestResourceAttributes.Public,
                new DataSegment(ms.ToArray())));
        }

        private static void WriteU32(Stream s, uint v)
        {
            for (int i = 0; i < 4; i++) s.WriteByte((byte)(v >> (8 * i)));
        }
    }

    /// Value-type test for signatures (used for stub boxing).
    internal static class Types
    {
        public static bool IsValueType(TypeSignature ts)
        {
            CorLibTypeSignature c = ts as CorLibTypeSignature;
            if (c != null)
            {
                switch (c.ElementType)
                {
                    case ElementType.Boolean:
                    case ElementType.Char:
                    case ElementType.I1:
                    case ElementType.U1:
                    case ElementType.I2:
                    case ElementType.U2:
                    case ElementType.I4:
                    case ElementType.U4:
                    case ElementType.I8:
                    case ElementType.U8:
                    case ElementType.R4:
                    case ElementType.R8:
                    case ElementType.I:
                    case ElementType.U:
                        return true;
                    default:
                        return false;
                }
            }
            return ts.IsValueType;
        }
    }
}
