using System;
using System.Reflection;
using BsVm.Format;

namespace BsVm.Runtime
{
    /// One decoded instruction. Which fields are used depends on Op (see Blob.cs).
    internal sealed class Ins
    {
        public VOp Op;
        public int A;          // local/arg index, string index, ref index, condition, conv kind, or branch target
        public int B;          // second branch target (BrCmp)
        public long L;         // PushI4 / PushI8 value
        public double D;       // PushR4 / PushR8 value
        public int[] T;        // Switch targets
        public CallSite Site;  // cached call/field/array site (built on first execution)
    }

    internal sealed class Clause
    {
        public bool IsCatch;
        public int TryStart, TryEnd;          // instruction indices, TryEnd exclusive
        public int HandlerStart, HandlerEnd;  // instruction indices, HandlerEnd exclusive
        public Type CatchType;                // catch clauses only
    }

    /// A decoded and fully validated protected method.
    internal sealed class VmMethod
    {
        public int Id;
        public int MaxStack;
        public int NumLocals;
        public int NumArgs;            // includes `this` for instance methods
        public bool HasReturn;
        public Type RetType;           // System.Void for void methods
        public Type[] LocalTypes;
        public Type[] ArgTypes;        // NumArgs entries; `this` is the declaring type
        public Ins[] Code;
        public Clause[] Clauses;
        public string[] Strings;
        public object[] Refs;          // Type, MethodBase or FieldInfo per the reference table
    }

    /// A generated call site: unboxes its arguments, performs the operation, boxes the result.
    internal sealed class CallSite
    {
        public Func<object[], object> Fn;
        public Type[] Args;   // static types of the arguments, in stack order
        public Type Result;   // static result type, or null when nothing is pushed
    }

    /// A method pointer pushed by ldftn / ldvirtftn; consumed by newobj of a delegate type.
    internal sealed class FnPtr
    {
        public readonly MethodBase Method;
        public FnPtr(MethodBase m) { Method = m; }
    }

    /// Activation record of one protected method call.
    internal sealed class Frame
    {
        public readonly VmMethod M;
        public readonly Slot[] Stack;
        public int Sp;
        public readonly Slot[] Locals;
        public readonly Slot[] Args;
        public readonly Exception[] HandlerExc;   // exception being handled by each catch clause (for rethrow)

        public Frame(VmMethod m)
        {
            M = m;
            Stack = new Slot[m.MaxStack + 1];
            Locals = new Slot[m.NumLocals];
            for (int i = 0; i < m.NumLocals; i++) Locals[i] = Slot.DefaultFor(m.LocalTypes[i]);
            Args = new Slot[m.NumArgs];
            HandlerExc = new Exception[m.Clauses.Length];
        }

        public void Push(Slot s)
        {
            if (Sp >= Stack.Length) throw new InvalidProgramException("BsVm: stack overflow");
            Stack[Sp++] = s;
        }

        public Slot Pop()
        {
            if (Sp <= 0) throw new InvalidProgramException("BsVm: stack underflow");
            return Stack[--Sp];
        }

        public Slot Peek()
        {
            if (Sp <= 0) throw new InvalidProgramException("BsVm: stack underflow");
            return Stack[Sp - 1];
        }
    }
}
