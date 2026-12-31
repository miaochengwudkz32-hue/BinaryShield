using System;
using System.Collections.Generic;
using System.Linq;
using AsmResolver;
using AsmResolver.DotNet;
using AsmResolver.DotNet.Code.Cil;
using AsmResolver.DotNet.Collections;
using AsmResolver.PE.DotNet.Cil;
using AsmResolver.PE.DotNet.Metadata.Tables;
using AsmResolver.DotNet.Signatures;
using BsVm.Format;

namespace BsVm.Rewriter
{
    /// One instruction of the VM code. Branch targets are first kept as original IL positions (Target,
    /// Target2, Targets) and rewritten to VM indices once the whole body has been translated.
    internal sealed class VIns
    {
        public VOp Op;
        public int A;             // condition (Cmp, BrCmp), conversion kind (Conv*), local/arg index (LdLoc..StArg)
        public long L;            // PushI4 / PushI8
        public double D;          // PushR4 / PushR8
        public string Str;        // PushStr
        public object Ref;        // ITypeDefOrRef, IFieldDescriptor or IMethodDescriptor (ref ops)
        public int Target = -1;   // branch target (IL position, then VM index)
        public int[] Targets;     // switch targets
        public int Local = -1;    // reference-table index inside the method blob (set by the encoder)

        public VIns(VOp op) { Op = op; }
    }

    internal sealed class VClause
    {
        public bool IsCatch;
        public int TryStart, TryEnd, HandlerStart, HandlerEnd;   // VM indices
        public ITypeDefOrRef CatchType;
    }

    /// A method body translated to VM code, with everything the blob needs.
    internal sealed class CompiledMethod
    {
        public MethodDefinition Method;
        public int Id;
        public string Key;                 // "Type::FullName" key used by the verifier
        public VIns[] Code;
        public VClause[] Clauses;
        public ITypeDefOrRef[] LocalTypes;
        public ITypeDefOrRef[] ArgTypes;   // `this` first for instance methods
        public ITypeDefOrRef RetType;      // System.Void for void methods
        public bool HasReturn;
        public int MaxStack;
    }

    /// Thrown when a method cannot be translated; Code is the reason code (spec section 7).
    internal sealed class MethodRefusal : Exception
    {
        public readonly string Code;
        public MethodRefusal(string code, string detail) : base(detail) { Code = code; }
    }

    /// Reason analysis (spec section 7, class D) and translation of IL to VM code.
    internal static class Compiler
    {
        // Priority when several reasons apply to one method (module_4a/spec.md section 15.2).
        private static readonly string[] Priority =
        {
            "NATIVE", "CCTOR", "GEN", "ARGS", "ASYNC", "ITER", "ADDR", "PTR", "EH", "VT", "PREFIX", "OP", "STACK", "CGEN", "XAML",
        };

        public static string PickReason(IEnumerable<string> found)
        {
            HashSet<string> set = new HashSet<string>(found);
            foreach (string p in Priority)
            {
                if (set.Contains(p)) return p;
            }
            return null;
        }

        /// Reasons that can be read from the method's metadata and instructions without translating it.
        public static string StaticReason(MethodDefinition m, ISet<string> xamlClasses)
        {
            List<string> found = new List<string>();
            CilMethodBody body = m.CilMethodBody;

            if (m.IsPInvokeImpl || m.IsInternalCall || body == null || m.IsAbstract || HasAttr(m.CustomAttributes, "UnmanagedCallersOnlyAttribute"))
            {
                found.Add("NATIVE");
            }
            if (m.IsConstructor && m.IsStatic) found.Add("CCTOR");
            if (m.DeclaringType.GenericParameters.Count > 0 || m.HasGenericParameters) found.Add("GEN");
            if (((int)m.Signature.Attributes & 0x0F) == 0x05) found.Add("ARGS");
            if (HasAttr(m.CustomAttributes, "AsyncStateMachineAttribute") || Implements(m.DeclaringType, "System.Runtime.CompilerServices.IAsyncStateMachine")) found.Add("ASYNC");
            if (HasAttr(m.CustomAttributes, "IteratorStateMachineAttribute")) found.Add("ITER");
            if (m.Signature.ReturnType is ByReferenceTypeSignature || m.Signature.ParameterTypes.Any(p => p is ByReferenceTypeSignature)) found.Add("ADDR");
            // Generated code is not what the user wrote (spec 7, reasons CGEN and XAML; 2026-12-30).
            if (IsCompilerGeneratedType(m.DeclaringType)) found.Add("CGEN");
            if (body == null) return PickReason(found);
            if (UsesXamlRuntime(body) || InXamlClass(m.DeclaringType, xamlClasses)) found.Add("XAML");

            foreach (CilExceptionHandler h in body.ExceptionHandlers)
            {
                if (h.HandlerType == CilExceptionHandlerType.Filter || h.HandlerType == CilExceptionHandlerType.Fault) found.Add("EH");
            }
            if (!m.IsStatic && m.DeclaringType.IsValueType) found.Add("VT");
            foreach (CilLocalVariable lv in body.LocalVariables)
            {
                if (lv.VariableType is ByReferenceTypeSignature) found.Add("ADDR");
                if (lv.VariableType is PinnedTypeSignature) found.Add("PTR");
            }

            IList<CilInstruction> ins = body.Instructions;
            Dictionary<int, int> narrow = Narrow.Find(body);
            for (int i = 0; i < ins.Count; i++)
            {
                string mn = ins[i].OpCode.Mnemonic;
                if (Narrow.IsAddressOp(mn))
                {
                    if (!narrow.ContainsKey(i)) found.Add("ADDR");   // D13 (b): narrow sites are not ADDR
                }
                else if (mn.StartsWith("ldind.", StringComparison.Ordinal) || mn.StartsWith("stind.", StringComparison.Ordinal)
                    || mn == "localloc" || mn == "cpblk" || mn == "initblk" || mn == "calli" || mn == "jmp" || mn == "ldobj" || mn == "stobj")
                {
                    found.Add("PTR");
                }
                else if (mn == "ldftn" || mn == "ldvirtftn")
                {
                    // Only the standard delegate-construction pattern is supported: ldftn/ldvirtftn directly followed by newobj of a delegate.
                    bool delegateNew = i + 1 < ins.Count && ins[i + 1].OpCode.Mnemonic == "newobj" && IsDelegateCtor(ins[i + 1].Operand);
                    if (!delegateNew) found.Add("PTR");
                }
                else if (mn == "constrained." || mn == "initobj" || mn == "mkrefany" || mn == "refanyval" || mn == "refanytype")
                {
                    found.Add("VT");
                }
                else if (mn == "arglist")
                {
                    found.Add("ARGS");
                }
                else if (mn == "no.")
                {
                    found.Add("PREFIX");
                }
            }
            return PickReason(found);
        }

        public static CompiledMethod Compile(MethodDefinition m, int id, ModuleDefinition mod)
        {
            CilMethodBody body = m.CilMethodBody;
            IList<CilInstruction> ins = body.Instructions;
            int n = ins.Count;

            Dictionary<CilInstruction, int> pos = new Dictionary<CilInstruction, int>(ReferenceEqualityComparer.Instance);
            for (int i = 0; i < n; i++) pos[ins[i]] = i;

            Dictionary<int, int> narrow = Narrow.Find(body);                  // address index -> call index
            HashSet<int> narrowCalls = new HashSet<int>(narrow.Values);       // calls to rewrite as callvirt Object::

            int[] outIdx = new int[n + 1];
            List<VIns> outList = new List<VIns>();
            for (int i = 0; i < n; i++)
            {
                outIdx[i] = outList.Count;
                CilInstruction instr = ins[i];
                string mn = instr.OpCode.Mnemonic;
                if (mn == "tail." || mn == "unaligned." || mn == "volatile." || mn == "readonly.") continue;   // spec section 7, PREFIX row
                if (mn == "no.") throw new MethodRefusal("PREFIX", "no. prefix");
                if (mn == "constrained.") throw new MethodRefusal("VT", "constrained. prefix");
                if (mn == "unbox")
                {
                    // Peephole: unbox T; ldobj T  ->  unbox.any T (value copy). Any other unbox is refused.
                    CilInstruction next = i + 1 < n ? ins[i + 1] : null;
                    if (next != null && next.OpCode.Mnemonic == "ldobj" && SameType(instr.Operand, next.Operand))
                    {
                        outList.Add(new VIns(VOp.UnboxAny) { Ref = instr.Operand });
                        outIdx[i + 1] = outList.Count;
                        i++;
                        continue;
                    }
                    throw new MethodRefusal("OP", "unbox without ldobj");
                }
                if (narrow.ContainsKey(i))
                {
                    EmitNarrowLoad(outList, instr, ins[narrow[i]], m);
                    continue;
                }
                if (narrowCalls.Contains(i))
                {
                    IMethodDescriptor target = (IMethodDescriptor)instr.Operand;
                    outList.Add(new VIns(VOp.CallVirt) { Ref = ObjectMethod(mod, target.Name.ToString(), ParamCount(target)) });
                    continue;
                }
                outList.Add(Translate(instr, pos, n, mod, m));
            }
            outIdx[n] = outList.Count;
            VIns[] code = outList.ToArray();
            foreach (VIns v in code)
            {
                if (v.Target >= 0) v.Target = outIdx[v.Target];
                if (v.Targets != null)
                {
                    for (int k = 0; k < v.Targets.Length; k++) v.Targets[k] = outIdx[v.Targets[k]];
                }
            }
            if (code.Length == 0) throw new MethodRefusal("OP", "empty body");

            List<VClause> clauses = new List<VClause>();
            foreach (CilExceptionHandler h in body.ExceptionHandlers)
            {
                VClause c = new VClause();
                c.IsCatch = h.HandlerType == CilExceptionHandlerType.Exception;
                if (h.HandlerType != CilExceptionHandlerType.Exception && h.HandlerType != CilExceptionHandlerType.Finally)
                {
                    throw new MethodRefusal("EH", "filter or fault clause");
                }
                c.TryStart = outIdx[PosOf(h.TryStart, pos, n)];
                c.TryEnd = outIdx[PosOf(h.TryEnd, pos, n)];
                c.HandlerStart = outIdx[PosOf(h.HandlerStart, pos, n)];
                c.HandlerEnd = outIdx[PosOf(h.HandlerEnd, pos, n)];
                if (c.IsCatch) c.CatchType = h.ExceptionType;
                if (c.IsCatch && c.CatchType == null) throw new MethodRefusal("OP", "catch clause without a type");
                if (!(c.TryStart < c.TryEnd && c.HandlerStart < c.HandlerEnd)) throw new MethodRefusal("OP", "empty protected range");
                clauses.Add(c);
            }

            CompiledMethod cm = new CompiledMethod();
            cm.Method = m;
            cm.Id = id;
            cm.Key = m.DeclaringType.FullName + "::" + m.FullName;
            cm.Code = code;
            cm.Clauses = clauses.ToArray();
            cm.LocalTypes = body.LocalVariables.Select(lv => TypeOf(lv.VariableType)).ToArray();

            List<ITypeDefOrRef> args = new List<ITypeDefOrRef>();
            if (m.Signature.HasThis) args.Add(m.DeclaringType);
            foreach (TypeSignature p in m.Signature.ParameterTypes) args.Add(TypeOf(p));
            cm.ArgTypes = args.ToArray();
            cm.HasReturn = m.Signature.ReturnsValue;
            cm.RetType = cm.HasReturn ? TypeOf(m.Signature.ReturnType) : mod.DefaultImporter.ImportType(typeof(void));
            cm.MaxStack = CheckStack(cm);
            return cm;
        }

        /// D13 (b): the address becomes a plain load of the same value, followed by a box of the primitive type.
        /// Stack effect is unchanged: the address (or array and index for ldelema) is replaced by a value.
        private static void EmitNarrowLoad(List<VIns> outList, CilInstruction addr, CilInstruction call, MethodDefinition m)
        {
            VIns load;
            switch (addr.OpCode.Mnemonic)
            {
                case "ldloca":
                case "ldloca.s":
                    load = Idx(VOp.LdLoc, ((CilLocalVariable)addr.Operand).Index);
                    break;
                case "ldarga":
                case "ldarga.s":
                    load = Idx(VOp.LdArg, ArgIndex((Parameter)addr.Operand, m));
                    break;
                case "ldflda":
                    load = new VIns(VOp.LdFld) { Ref = (IFieldDescriptor)addr.Operand };
                    break;
                case "ldsflda":
                    load = new VIns(VOp.LdSFld) { Ref = (IFieldDescriptor)addr.Operand };
                    break;
                case "ldelema":
                    load = new VIns(VOp.LdElem) { Ref = (ITypeDefOrRef)addr.Operand };
                    break;
                default:
                    throw new MethodRefusal("ADDR", "address operation outside the narrow rule: " + addr.OpCode.Mnemonic);
            }
            outList.Add(load);
            IMethodDescriptor target = (IMethodDescriptor)call.Operand;
            outList.Add(new VIns(VOp.Box) { Ref = (ITypeDefOrRef)target.DeclaringType });
        }

        /// The Object method that the rewritten call dispatches to (ToString, GetHashCode, or Equals(object)).
        private static IMethodDescriptor ObjectMethod(ModuleDefinition mod, string name, int paramCount)
        {
            var mi = paramCount == 0 ? typeof(object).GetMethod(name, Type.EmptyTypes) : typeof(object).GetMethod(name, new[] { typeof(object) });
            if (mi == null) throw new MethodRefusal("OP", "no Object." + name);
            return mod.DefaultImporter.ImportMethod(mi);
        }

        private static int ParamCount(IMethodDescriptor md)
        {
            MethodSignature sig = md.Signature as MethodSignature;
            if (sig == null) throw new MethodRefusal("OP", "call without a method signature");
            return sig.ParameterTypes.Count;
        }

        private static int PosOf(ICilLabel label, Dictionary<CilInstruction, int> pos, int n)
        {
            CilInstructionLabel il = label as CilInstructionLabel;
            if (il == null || il.Instruction == null) return n;
            int p;
            if (!pos.TryGetValue(il.Instruction, out p)) throw new MethodRefusal("OP", "label outside the body");
            return p;
        }

        private static int PosOf(CilInstruction target, Dictionary<CilInstruction, int> pos, int n)
        {
            if (target == null) return n;
            int p;
            if (!pos.TryGetValue(target, out p)) throw new MethodRefusal("OP", "branch outside the body");
            return p;
        }

        private static VIns Translate(CilInstruction instr, Dictionary<CilInstruction, int> pos, int n, ModuleDefinition mod, MethodDefinition m)
        {
            string mn = instr.OpCode.Mnemonic;
            object op = instr.Operand;
            switch (mn)
            {
                case "nop": return new VIns(VOp.Nop);
                case "break": return new VIns(VOp.Nop);
                case "ldc.i4.m1": return I4(-1);
                case "ldc.i4.0": return I4(0);
                case "ldc.i4.1": return I4(1);
                case "ldc.i4.2": return I4(2);
                case "ldc.i4.3": return I4(3);
                case "ldc.i4.4": return I4(4);
                case "ldc.i4.5": return I4(5);
                case "ldc.i4.6": return I4(6);
                case "ldc.i4.7": return I4(7);
                case "ldc.i4.8": return I4(8);
                case "ldc.i4.s": return I4(Convert.ToInt64(op));
                case "ldc.i4": return I4(Convert.ToInt64(op));
                case "ldc.i8": return new VIns(VOp.PushI8) { L = Convert.ToInt64(op) };
                case "ldc.r4": return new VIns(VOp.PushR4) { D = Convert.ToSingle(op) };
                case "ldc.r8": return new VIns(VOp.PushR8) { D = Convert.ToDouble(op) };
                case "ldnull": return new VIns(VOp.PushNull);
                case "ldstr": return new VIns(VOp.PushStr) { Str = (string)op };
                case "dup": return new VIns(VOp.Dup);
                case "pop": return new VIns(VOp.Pop);

                case "ldloc.0": return Idx(VOp.LdLoc, 0);
                case "ldloc.1": return Idx(VOp.LdLoc, 1);
                case "ldloc.2": return Idx(VOp.LdLoc, 2);
                case "ldloc.3": return Idx(VOp.LdLoc, 3);
                case "ldloc.s":
                case "ldloc": return Idx(VOp.LdLoc, ((CilLocalVariable)op).Index);
                case "stloc.0": return Idx(VOp.StLoc, 0);
                case "stloc.1": return Idx(VOp.StLoc, 1);
                case "stloc.2": return Idx(VOp.StLoc, 2);
                case "stloc.3": return Idx(VOp.StLoc, 3);
                case "stloc.s":
                case "stloc": return Idx(VOp.StLoc, ((CilLocalVariable)op).Index);
                case "ldarg.0": return Idx(VOp.LdArg, 0);
                case "ldarg.1": return Idx(VOp.LdArg, 1);
                case "ldarg.2": return Idx(VOp.LdArg, 2);
                case "ldarg.3": return Idx(VOp.LdArg, 3);
                case "ldarg.s":
                case "ldarg": return Idx(VOp.LdArg, ArgIndex((Parameter)op, m));
                case "starg.s":
                case "starg": return Idx(VOp.StArg, ArgIndex((Parameter)op, m));

                case "add": return new VIns(VOp.Add);
                case "sub": return new VIns(VOp.Sub);
                case "mul": return new VIns(VOp.Mul);
                case "div": return new VIns(VOp.Div);
                case "div.un": return new VIns(VOp.DivUn);
                case "rem": return new VIns(VOp.Rem);
                case "rem.un": return new VIns(VOp.RemUn);
                case "and": return new VIns(VOp.And);
                case "or": return new VIns(VOp.Or);
                case "xor": return new VIns(VOp.Xor);
                case "not": return new VIns(VOp.Not);
                case "neg": return new VIns(VOp.Neg);
                case "shl": return new VIns(VOp.Shl);
                case "shr": return new VIns(VOp.Shr);
                case "shr.un": return new VIns(VOp.ShrUn);
                case "add.ovf": return new VIns(VOp.AddOvf);
                case "add.ovf.un": return new VIns(VOp.AddOvfUn);
                case "sub.ovf": return new VIns(VOp.SubOvf);
                case "sub.ovf.un": return new VIns(VOp.SubOvfUn);
                case "mul.ovf": return new VIns(VOp.MulOvf);
                case "mul.ovf.un": return new VIns(VOp.MulOvfUn);
                case "ckfinite": return new VIns(VOp.CkFinite);

                case "ceq": return new VIns(VOp.Cmp) { A = (int)VCond.Eq };
                case "cgt": return new VIns(VOp.Cmp) { A = (int)VCond.Gt };
                case "cgt.un": return new VIns(VOp.Cmp) { A = (int)VCond.GtUn };
                case "clt": return new VIns(VOp.Cmp) { A = (int)VCond.Lt };
                case "clt.un": return new VIns(VOp.Cmp) { A = (int)VCond.LtUn };

                case "br":
                case "br.s":
                    return Branch(VOp.Br, op, pos, n);
                case "brfalse":
                case "brfalse.s":
                case "brnull":
                case "brnull.s":
                case "brzero":
                case "brzero.s":
                    return Branch(VOp.BrFalse, op, pos, n);
                case "brtrue":
                case "brtrue.s":
                    return Branch(VOp.BrTrue, op, pos, n);
                case "beq":
                case "beq.s":
                    return BranchCmp(VCond.Eq, op, pos, n);
                case "bge":
                case "bge.s":
                    return BranchCmp(VCond.Ge, op, pos, n);
                case "bgt":
                case "bgt.s":
                    return BranchCmp(VCond.Gt, op, pos, n);
                case "ble":
                case "ble.s":
                    return BranchCmp(VCond.Le, op, pos, n);
                case "blt":
                case "blt.s":
                    return BranchCmp(VCond.Lt, op, pos, n);
                case "bne.un":
                case "bne.un.s":
                    return BranchCmp(VCond.NeUn, op, pos, n);
                case "bge.un":
                case "bge.un.s":
                    return BranchCmp(VCond.GeUn, op, pos, n);
                case "bgt.un":
                case "bgt.un.s":
                    return BranchCmp(VCond.GtUn, op, pos, n);
                case "ble.un":
                case "ble.un.s":
                    return BranchCmp(VCond.LeUn, op, pos, n);
                case "blt.un":
                case "blt.un.s":
                    return BranchCmp(VCond.LtUn, op, pos, n);
                case "switch":
                {
                    IList<ICilLabel> labels = (IList<ICilLabel>)op;
                    int[] targets = new int[labels.Count];
                    for (int k = 0; k < labels.Count; k++) targets[k] = PosOf(labels[k], pos, n);
                    return new VIns(VOp.Switch) { Targets = targets };
                }
                case "ret": return new VIns(VOp.Ret);
                case "leave":
                case "leave.s":
                    return Branch(VOp.Leave, op, pos, n);
                case "endfinally": return new VIns(VOp.EndFinally);
                case "throw": return new VIns(VOp.Throw);
                case "rethrow": return new VIns(VOp.Rethrow);

                case "newarr": return new VIns(VOp.NewArr) { Ref = (ITypeDefOrRef)op };
                case "ldlen": return new VIns(VOp.LdLen);
                case "ldelem.i1": return Elem(VOp.LdElem, typeof(sbyte), mod);
                case "ldelem.u1": return Elem(VOp.LdElem, typeof(byte), mod);
                case "ldelem.i2": return Elem(VOp.LdElem, typeof(short), mod);
                case "ldelem.u2": return Elem(VOp.LdElem, typeof(ushort), mod);
                case "ldelem.i4": return Elem(VOp.LdElem, typeof(int), mod);
                case "ldelem.u4": return Elem(VOp.LdElem, typeof(uint), mod);
                case "ldelem.i8": return Elem(VOp.LdElem, typeof(long), mod);
                case "ldelem.i": return Elem(VOp.LdElem, typeof(IntPtr), mod);
                case "ldelem.r4": return Elem(VOp.LdElem, typeof(float), mod);
                case "ldelem.r8": return Elem(VOp.LdElem, typeof(double), mod);
                case "ldelem.ref": return Elem(VOp.LdElem, typeof(object), mod);
                case "ldelem": return new VIns(VOp.LdElem) { Ref = (ITypeDefOrRef)op };
                case "stelem.i1": return Elem(VOp.StElem, typeof(sbyte), mod);
                case "stelem.i2": return Elem(VOp.StElem, typeof(short), mod);
                case "stelem.i4": return Elem(VOp.StElem, typeof(int), mod);
                case "stelem.i8": return Elem(VOp.StElem, typeof(long), mod);
                case "stelem.i": return Elem(VOp.StElem, typeof(IntPtr), mod);
                case "stelem.r4": return Elem(VOp.StElem, typeof(float), mod);
                case "stelem.r8": return Elem(VOp.StElem, typeof(double), mod);
                case "stelem.ref": return Elem(VOp.StElem, typeof(object), mod);
                case "stelem": return new VIns(VOp.StElem) { Ref = (ITypeDefOrRef)op };

                case "ldfld": return new VIns(VOp.LdFld) { Ref = (IFieldDescriptor)op };
                case "stfld": return new VIns(VOp.StFld) { Ref = (IFieldDescriptor)op };
                case "ldsfld": return new VIns(VOp.LdSFld) { Ref = (IFieldDescriptor)op };
                case "stsfld": return new VIns(VOp.StSFld) { Ref = (IFieldDescriptor)op };
                case "box": return new VIns(VOp.Box) { Ref = (ITypeDefOrRef)op };
                case "unbox.any": return new VIns(VOp.UnboxAny) { Ref = (ITypeDefOrRef)op };
                case "castclass": return new VIns(VOp.CastClass) { Ref = (ITypeDefOrRef)op };
                case "isinst": return new VIns(VOp.IsInst) { Ref = (ITypeDefOrRef)op };
                case "ldtoken":
                    if (op is ITypeDefOrRef || op is IFieldDescriptor || op is IMethodDescriptor) return new VIns(VOp.LdToken) { Ref = op };
                    throw new MethodRefusal("OP", "ldtoken operand");
                case "call": return new VIns(VOp.Call) { Ref = (IMethodDescriptor)op };
                case "callvirt": return new VIns(VOp.CallVirt) { Ref = (IMethodDescriptor)op };
                case "newobj": return new VIns(VOp.NewObj) { Ref = (IMethodDescriptor)op };
                case "ldftn": return new VIns(VOp.LdFtn) { Ref = (IMethodDescriptor)op };
                case "ldvirtftn": return new VIns(VOp.LdVirtFtn) { Ref = (IMethodDescriptor)op };
            }
            if (mn.StartsWith("conv.", StringComparison.Ordinal)) return Conv(mn);
            throw new MethodRefusal("OP", "opcode " + mn);
        }

        private static VIns Conv(string mn)
        {
            string rest = mn.Substring(5);
            bool ovf = false, un = false;
            if (rest.StartsWith("ovf.", StringComparison.Ordinal))
            {
                ovf = true;
                rest = rest.Substring(4);
            }
            // conv.r.un is itself an unsigned conversion (not a ".un" suffix); only conv.ovf.X.un takes the suffix.
            if (rest != "r.un" && rest.EndsWith(".un", StringComparison.Ordinal))
            {
                if (!ovf) throw new MethodRefusal("OP", mn);
                un = true;
                rest = rest.Substring(0, rest.Length - 3);
            }
            VConv kind;
            switch (rest)
            {
                case "i1": kind = VConv.I1; break;
                case "u1": kind = VConv.U1; break;
                case "i2": kind = VConv.I2; break;
                case "u2": kind = VConv.U2; break;
                case "i4": kind = VConv.I4; break;
                case "u4": kind = VConv.U4; break;
                case "i8": kind = VConv.I8; break;
                case "u8": kind = VConv.U8; break;
                case "r4": kind = VConv.R4; break;
                case "r8": kind = VConv.R8; break;
                case "r.un": kind = VConv.RUn; break;
                case "i": kind = VConv.I; break;
                case "u": kind = VConv.U; break;
                default: throw new MethodRefusal("OP", mn);
            }
            if (rest == "r.un" && ovf) throw new MethodRefusal("OP", mn);
            VOp op = !ovf ? VOp.Conv : (un ? VOp.ConvOvfUn : VOp.ConvOvf);
            return new VIns(op) { A = (int)kind };
        }

        private static VIns I4(long v)
        {
            return new VIns(VOp.PushI4) { L = v };
        }

        private static VIns Idx(VOp op, int index)
        {
            return new VIns(op) { A = index };
        }

        private static VIns Branch(VOp op, object label, Dictionary<CilInstruction, int> pos, int n)
        {
            return new VIns(op) { Target = PosOf(label as ICilLabel, pos, n) };
        }

        private static VIns BranchCmp(VCond cond, object label, Dictionary<CilInstruction, int> pos, int n)
        {
            return new VIns(VOp.BrCmp) { A = (int)cond, Target = PosOf(label as ICilLabel, pos, n) };
        }

        private static VIns Elem(VOp op, Type t, ModuleDefinition mod)
        {
            return new VIns(op) { Ref = mod.DefaultImporter.ImportType(t) };
        }

        /// IL argument index from a Parameter operand. Sequence is 1-based for explicit parameters (ECMA-335 II.22.33).
        private static int ArgIndex(Parameter p, MethodDefinition m)
        {
            return p.Sequence - 1 + (m.Signature.HasThis ? 1 : 0);
        }

        private static bool SameType(object a, object b)
        {
            ITypeDefOrRef ta = a as ITypeDefOrRef, tb = b as ITypeDefOrRef;
            return ta != null && tb != null && ta.FullName == tb.FullName;
        }

        /// A delegate constructor has the signature (object target, native int method) and is a newobj of a
        /// delegate type. The signature is checked instead of the type, because references to delegate types
        /// from other assemblies cannot be resolved here.
        private static bool IsDelegateCtor(object op)
        {
            IMethodDescriptor md = op as IMethodDescriptor;
            if (md == null || md.Name != ".ctor") return false;
            MethodSignature sig = md.Signature as MethodSignature;
            if (sig == null || sig.ParameterTypes.Count != 2) return false;
            CorLibTypeSignature p0 = sig.ParameterTypes[0] as CorLibTypeSignature;
            CorLibTypeSignature p1 = sig.ParameterTypes[1] as CorLibTypeSignature;
            return p0 != null && p1 != null && p0.ElementType == ElementType.Object && p1.ElementType == ElementType.I;
        }

        private static bool Implements(TypeDefinition t, string iface)
        {
            foreach (InterfaceImplementation ii in t.Interfaces)
            {
                if (ii.Interface != null && ii.Interface.FullName == iface) return true;
            }
            return false;
        }

        private static bool HasAttr(IList<AsmResolver.DotNet.CustomAttribute> attrs, string name)
        {
            foreach (AsmResolver.DotNet.CustomAttribute a in attrs)
            {
                if (a.Constructor == null || a.Constructor.DeclaringType == null) continue;
                string full = a.Constructor.DeclaringType.FullName;
                if (full == name || full.EndsWith("." + name, StringComparison.Ordinal)) return true;
            }
            return false;
        }

        // ----- generated members (spec 7, reasons CGEN and XAML; 2026-12-30) -----

        /// Namespaces of Avalonia's XAML runtime and of the XAML compiler's output. Obfuscar does not rename
        /// types in these namespaces (SkipNamespace rule), so their names survive protection.
        private static readonly string[] XamlRuntimePrefixes = { "CompiledAvaloniaXaml.", "Avalonia.Markup.Xaml.XamlIl.Runtime." };

        /// True if a method body calls or refers to a member or type of the XAML runtime (fields are not checked).
        private static bool UsesXamlRuntime(CilMethodBody body)
        {
            foreach (CilInstruction ins in body.Instructions)
            {
                string tn = OperandTypeName(ins.Operand);
                if (tn == null) continue;
                foreach (string p in XamlRuntimePrefixes)
                {
                    if (tn.StartsWith(p, StringComparison.Ordinal)) return true;
                }
            }
            return false;
        }

        /// Full name of the type an operand refers to: the declaring type of a method, or the type itself.
        private static string OperandTypeName(object op)
        {
            IMethodDescriptor md = op as IMethodDescriptor;
            if (md != null) return md.DeclaringType == null ? null : md.DeclaringType.FullName;
            ITypeDefOrRef td = op as ITypeDefOrRef;
            return td == null ? null : td.FullName;
        }

        /// True if the type or an enclosing type carries CompilerGeneratedAttribute (C# compiler output such as
        /// <>c closures, display classes and state machines). The attribute survives Obfuscar's renaming.
        private static bool IsCompilerGeneratedType(TypeDefinition t)
        {
            for (TypeDefinition x = t; x != null; x = x.DeclaringType)
            {
                if (HasAttr(x.CustomAttributes, "CompilerGeneratedAttribute")) return true;
            }
            return false;
        }

        /// Full names of the types whose methods use the XAML runtime: the view and application classes that the
        /// XAML compiler adds members to (populate methods).
        public static HashSet<string> XamlClassNames(ModuleDefinition mod)
        {
            HashSet<string> names = new HashSet<string>(StringComparer.Ordinal);
            foreach (TypeDefinition t in mod.GetAllTypes())
            {
                foreach (MethodDefinition m in t.Methods)
                {
                    if (m.CilMethodBody != null && UsesXamlRuntime(m.CilMethodBody))
                    {
                        names.Add(t.FullName);
                        break;
                    }
                }
            }
            return names;
        }

        /// True if the type is nested (at any depth) in one of the XAML classes. The XAML compiler puts its helper
        /// types there (DynamicSetters_N), and those helpers do not refer to the XAML runtime themselves.
        private static bool InXamlClass(TypeDefinition t, ISet<string> xamlClasses)
        {
            for (TypeDefinition x = t.DeclaringType; x != null; x = x.DeclaringType)
            {
                if (xamlClasses.Contains(x.FullName)) return true;
            }
            return false;
        }

        /// Type of a signature as a type reference (for tables and for box/unbox operands).
        public static ITypeDefOrRef TypeOf(TypeSignature ts)
        {
            return ts.ToTypeDefOrRef();
        }

        // ----- stack depth analysis (spec section 8.1: block entry depths must agree) -----

        /// Returns the maximum stack depth. Throws MethodRefusal("STACK") if a join point disagrees.
        public static int CheckStack(CompiledMethod cm)
        {
            VIns[] code = cm.Code;
            int n = code.Length;
            int[] depth = new int[n];
            for (int i = 0; i < n; i++) depth[i] = -1;
            Stack<int> work = new Stack<int>();
            int max = 0;

            Action<int, int> reach = (target, d) =>
            {
                if (target < 0 || target >= n) throw new MethodRefusal("OP", "target out of range");
                if (depth[target] == -1)
                {
                    depth[target] = d;
                    work.Push(target);
                }
                else if (depth[target] != d)
                {
                    throw new MethodRefusal("STACK", "depth " + depth[target] + " vs " + d + " at " + target);
                }
            };

            if (n > 0) reach(0, 0);
            foreach (VClause c in cm.Clauses)
            {
                reach(c.HandlerStart, c.IsCatch ? 1 : 0);
            }

            while (work.Count > 0)
            {
                int i = work.Pop();
                int d = depth[i];
                VIns v = code[i];
                int pop, push;
                bool ends;
                Effect(v, cm, out pop, out push, out ends);
                if (d < pop) throw new MethodRefusal("STACK", "stack underflow at " + i + " (" + v.Op + ")");
                int nd = d - pop + push;
                if (d > max) max = d;
                if (nd > max) max = nd;

                switch (v.Op)
                {
                    case VOp.Br:
                        reach(v.Target, nd);
                        break;
                    case VOp.Leave:
                        reach(v.Target, 0);
                        break;
                    case VOp.BrTrue:
                    case VOp.BrFalse:
                    case VOp.BrCmp:
                        reach(v.Target, nd);
                        if (i + 1 < n) reach(i + 1, nd);
                        break;
                    case VOp.Switch:
                        foreach (int t in v.Targets) reach(t, nd);
                        if (i + 1 < n) reach(i + 1, nd);
                        break;
                    default:
                        if (!ends && i + 1 < n) reach(i + 1, nd);
                        break;
                }
            }
            return max + 1;
        }

        /// Pops and pushes of one VM instruction; ends = control does not fall through.
        private static void Effect(VIns v, CompiledMethod cm, out int pop, out int push, out bool ends)
        {
            ends = false;
            push = 0;
            pop = 0;
            switch (v.Op)
            {
                case VOp.Nop: break;
                case VOp.PushI4:
                case VOp.PushI8:
                case VOp.PushR4:
                case VOp.PushR8:
                case VOp.PushNull:
                case VOp.PushStr:
                case VOp.LdLoc:
                case VOp.LdArg:
                case VOp.LdSFld:
                case VOp.LdToken:
                case VOp.LdFtn:
                    push = 1;
                    break;
                case VOp.Dup: pop = 1; push = 2; break;
                case VOp.Pop:
                case VOp.StLoc:
                case VOp.StArg:
                case VOp.StSFld:
                case VOp.BrTrue:
                case VOp.BrFalse:
                case VOp.Switch:
                    pop = 1;
                    break;
                case VOp.Add: case VOp.Sub: case VOp.Mul: case VOp.Div: case VOp.DivUn: case VOp.Rem: case VOp.RemUn:
                case VOp.And: case VOp.Or: case VOp.Xor: case VOp.Shl: case VOp.Shr: case VOp.ShrUn:
                case VOp.AddOvf: case VOp.AddOvfUn: case VOp.SubOvf: case VOp.SubOvfUn: case VOp.MulOvf: case VOp.MulOvfUn:
                case VOp.Cmp:
                    pop = 2; push = 1;
                    break;
                case VOp.Not: case VOp.Neg: case VOp.CkFinite: case VOp.Conv: case VOp.ConvOvf: case VOp.ConvOvfUn:
                case VOp.NewArr: case VOp.LdLen: case VOp.LdFld: case VOp.Box: case VOp.UnboxAny: case VOp.CastClass:
                case VOp.IsInst: case VOp.LdVirtFtn:
                    pop = 1; push = 1;
                    break;
                case VOp.Br: ends = true; break;
                case VOp.BrCmp: pop = 2; break;
                case VOp.Ret:
                    pop = cm.HasReturn ? 1 : 0;
                    ends = true;
                    break;
                case VOp.Leave: ends = true; break;
                case VOp.EndFinally: ends = true; break;
                case VOp.Throw: pop = 1; ends = true; break;
                case VOp.Rethrow: ends = true; break;
                case VOp.LdElem: pop = 2; push = 1; break;
                case VOp.StElem: pop = 3; break;
                case VOp.StFld: pop = 2; break;
                case VOp.Call:
                case VOp.CallVirt:
                {
                    IMethodDescriptor md = (IMethodDescriptor)v.Ref;
                    MethodSignature sig = BaseSignature(md);
                    pop = sig.ParameterTypes.Count + (sig.HasThis ? 1 : 0);
                    push = sig.ReturnsValue ? 1 : 0;
                    break;
                }
                case VOp.NewObj:
                {
                    MethodSignature sig = BaseSignature((IMethodDescriptor)v.Ref);
                    pop = sig.ParameterTypes.Count;
                    push = 1;
                    break;
                }
                default:
                    throw new MethodRefusal("OP", "no stack effect for " + v.Op);
            }
        }

        private static MethodSignature BaseSignature(IMethodDescriptor md)
        {
            MethodSpecification spec = md as MethodSpecification;
            if (spec != null) return BaseSignature(spec.Method);
            MethodSignature sig = md.Signature as MethodSignature;
            if (sig == null) throw new MethodRefusal("OP", "method without a method signature");
            return sig;
        }
    }
}
