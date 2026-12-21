using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using AsmResolver.DotNet;
using AsmResolver.DotNet.Code.Cil;
using AsmResolver.DotNet.Collections;
using AsmResolver.DotNet.Signatures;
using AsmResolver.PE.DotNet.Cil;

namespace BsVm.Rewriter
{
    /// D13 (b) narrow rule (spec section 9, D13; section 7, ADDR row).
    /// An address taken for a primitive value, followed by ToString(), GetHashCode() or Equals(object) on that
    /// primitive, is rewritten to: load the value, box it, callvirt Object::<method>. The three methods are
    /// overrides of Object's virtual methods and do not keep or change the address, so the result is the same
    /// (research: 0 mismatches for the 12 primitive types, STEP 3). CompareTo, Equals(int) and every other
    /// instance method keep the ADDR exclusion.
    /// Extra conditions (STEP 6 review): the address must be of exactly the call's declaring type (not a pinned
    /// local, not a byref, not a generic parameter), and no branch target or try/handler boundary may lie in the
    /// rewritten window (address, call].
    internal static class Narrow
    {
        private static readonly HashSet<string> PrimitiveTypes = new HashSet<string>(StringComparer.Ordinal)
        {
            "System.Boolean", "System.Char", "System.SByte", "System.Byte", "System.Int16", "System.UInt16",
            "System.Int32", "System.UInt32", "System.Int64", "System.UInt64", "System.Single", "System.Double",
        };

        // A single instruction that pushes one value with no side effects on the stack below it.
        private static readonly Regex SimplePush = new Regex(
            @"^(ldc\..*|ldnull|ldstr|ldloc(\.[0-3]|\.s)?|ldarg(\.[0-3]|\.s)?)$", RegexOptions.CultureInvariant);

        public static bool IsAddressOp(string mn)
        {
            return mn == "ldloca" || mn == "ldloca.s" || mn == "ldarga" || mn == "ldarga.s"
                || mn == "ldflda" || mn == "ldsflda" || mn == "ldelema";
        }

        /// Maps the index of each narrow address instruction to the index of its call. Empty when nothing matches.
        public static Dictionary<int, int> Find(CilMethodBody body)
        {
            IList<CilInstruction> ins = body.Instructions;
            HashSet<int> labels = LabelIndices(body, ins);
            Dictionary<int, int> found = new Dictionary<int, int>();
            for (int i = 0; i < ins.Count; i++)
            {
                if (!IsAddressOp(ins[i].OpCode.Mnemonic)) continue;
                int call = CallFor(ins, i, labels);
                if (call >= 0) found[i] = call;
            }
            return found;
        }

        /// The call index for the address at i, or -1. Accepted shapes (nothing else, so no other stack effect is possible):
        ///   addr; call ToString() | GetHashCode()
        ///   addr; push; call Equals(object)
        ///   addr; push; box; call Equals(object)
        private static int CallFor(IList<CilInstruction> ins, int i, HashSet<int> labels)
        {
            int call;
            int argc;
            if (i + 1 < ins.Count && IsCall(ins[i + 1]))
            {
                call = i + 1;
                argc = 0;
            }
            else if (i + 2 < ins.Count && SimplePush.IsMatch(ins[i + 1].OpCode.Mnemonic) && IsCall(ins[i + 2]))
            {
                call = i + 2;
                argc = 1;
            }
            else if (i + 3 < ins.Count && SimplePush.IsMatch(ins[i + 1].OpCode.Mnemonic)
                && ins[i + 2].OpCode.Mnemonic == "box" && IsCall(ins[i + 3]))
            {
                call = i + 3;
                argc = 1;
            }
            else
            {
                return -1;
            }

            // A jump into the window (i, call] would reach the call with the value of the other path, not the
            // address this rewrite produces. So no label may point into the window.
            for (int b = i + 1; b <= call; b++)
            {
                if (labels.Contains(b)) return -1;
            }

            IMethodDescriptor md = (IMethodDescriptor)ins[call].Operand;
            if (!Matches(md, argc)) return -1;
            if (!AddressMatches(ins[i], md)) return -1;
            return call;
        }

        /// The address must point at a value of exactly the type the call is made on.
        private static bool AddressMatches(CilInstruction addr, IMethodDescriptor md)
        {
            string want = md.DeclaringType.FullName;
            switch (addr.OpCode.Mnemonic)
            {
                case "ldloca":
                case "ldloca.s":
                {
                    CilLocalVariable lv = addr.Operand as CilLocalVariable;
                    return lv != null && !(lv.VariableType is PinnedTypeSignature) && lv.VariableType.FullName == want;
                }
                case "ldarga":
                case "ldarga.s":
                {
                    Parameter p = addr.Operand as Parameter;
                    return p != null && p.ParameterType.FullName == want;
                }
                case "ldflda":
                case "ldsflda":
                {
                    IFieldDescriptor f = addr.Operand as IFieldDescriptor;
                    FieldSignature fs = f == null ? null : f.Signature as FieldSignature;
                    return fs != null && fs.FieldType.FullName == want;
                }
                case "ldelema":
                {
                    // ldelema carries the element type; it must be the primitive that the call is made on.
                    ITypeDescriptor element = addr.Operand as ITypeDescriptor;
                    return element != null && element.FullName == want;
                }
                default:
                    return false;
            }
        }

        /// Indices of the instructions that a branch, switch or try/handler boundary points at.
        private static HashSet<int> LabelIndices(CilMethodBody body, IList<CilInstruction> ins)
        {
            Dictionary<CilInstruction, int> index = new Dictionary<CilInstruction, int>(ReferenceEqualityComparer.Instance);
            for (int i = 0; i < ins.Count; i++) index[ins[i]] = i;

            HashSet<int> set = new HashSet<int>();
            foreach (CilInstruction x in ins)
            {
                AddLabel(set, index, x.Operand as ICilLabel);
                IList<ICilLabel> many = x.Operand as IList<ICilLabel>;
                if (many != null)
                {
                    foreach (ICilLabel lb in many) AddLabel(set, index, lb);
                }
            }
            foreach (CilExceptionHandler h in body.ExceptionHandlers)
            {
                AddLabel(set, index, h.TryStart);
                AddLabel(set, index, h.TryEnd);
                AddLabel(set, index, h.HandlerStart);
                AddLabel(set, index, h.HandlerEnd);
            }
            return set;
        }

        private static void AddLabel(HashSet<int> set, Dictionary<CilInstruction, int> index, ICilLabel label)
        {
            CilInstructionLabel il = label as CilInstructionLabel;
            if (il == null || il.Instruction == null) return;   // end of body: never inside a window
            int k;
            if (index.TryGetValue(il.Instruction, out k)) set.Add(k);
        }

        private static bool IsCall(CilInstruction x)
        {
            return x.OpCode.Mnemonic == "call" && x.Operand is IMethodDescriptor;
        }

        private static bool Matches(IMethodDescriptor md, int argc)
        {
            MethodSignature sig = md.Signature as MethodSignature;
            if (sig == null || !sig.HasThis || md.DeclaringType == null) return false;
            if (!PrimitiveTypes.Contains(md.DeclaringType.FullName)) return false;

            string name = md.Name.ToString();
            int n = sig.ParameterTypes.Count;
            if ((name == "ToString" || name == "GetHashCode") && n == 0 && argc == 0) return true;
            if (name == "Equals" && n == 1 && argc == 1 && sig.ParameterTypes[0].FullName == "System.Object") return true;
            return false;
        }
    }
}
