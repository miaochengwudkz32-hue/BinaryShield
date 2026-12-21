using System;
using System.Reflection;
using System.Runtime.ExceptionServices;
using BsVm.Format;

namespace BsVm.Runtime
{
    /// The interpreter loop and exception dispatch (spec section 8.6 and 8.7).
    internal static class Interp
    {
        /// Runs from instruction ip. Returns on RET (the return slot), or on END_FINALLY when inFinally.
        public static Slot Run(Frame f, int ip, bool inFinally)
        {
            VmMethod m = f.M;
            Ins[] code = m.Code;
            int opIp = ip;
            int searchFrom = 0;
            while (true)
            {
                Exception pending = null;
                try
                {
                    while (true)
                    {
                        opIp = ip;
                        Ins ins = code[ip];
                        ip++;
                        switch (ins.Op)
                        {
                            case VOp.Nop:
                                break;
                            case VOp.PushI4:
                                f.Push(Slot.Int4(ins.L));
                                break;
                            case VOp.PushI8:
                                f.Push(Slot.Int8(ins.L));
                                break;
                            case VOp.PushR4:
                                f.Push(Slot.Float4(ins.D));
                                break;
                            case VOp.PushR8:
                                f.Push(Slot.Float8(ins.D));
                                break;
                            case VOp.PushNull:
                                f.Push(Slot.Ref(null));
                                break;
                            case VOp.PushStr:
                                f.Push(Slot.Ref(m.Strings[ins.A]));
                                break;
                            case VOp.Dup:
                                f.Push(f.Peek());
                                break;
                            case VOp.Pop:
                                f.Pop();
                                break;
                            case VOp.LdLoc:
                                f.Push(f.Locals[ins.A]);
                                break;
                            case VOp.StLoc:
                                f.Locals[ins.A] = f.Pop();
                                break;
                            case VOp.LdArg:
                                f.Push(f.Args[ins.A]);
                                break;
                            case VOp.StArg:
                                f.Args[ins.A] = f.Pop();
                                break;

                            case VOp.Add:
                            case VOp.Sub:
                            case VOp.Mul:
                            case VOp.Div:
                            case VOp.DivUn:
                            case VOp.Rem:
                            case VOp.RemUn:
                            case VOp.And:
                            case VOp.Or:
                            case VOp.Xor:
                            case VOp.Shl:
                            case VOp.Shr:
                            case VOp.ShrUn:
                            case VOp.AddOvf:
                            case VOp.AddOvfUn:
                            case VOp.SubOvf:
                            case VOp.SubOvfUn:
                            case VOp.MulOvf:
                            case VOp.MulOvfUn:
                            {
                                Slot b = f.Pop();
                                Slot a = f.Pop();
                                f.Push(Ops.Arith(ins.Op, a, b));
                                break;
                            }
                            case VOp.Not:
                                f.Push(Ops.Not(f.Pop()));
                                break;
                            case VOp.Neg:
                                f.Push(Ops.Neg(f.Pop()));
                                break;
                            case VOp.CkFinite:
                                Ops.CheckFinite(f.Peek());
                                break;
                            case VOp.Cmp:
                            {
                                Slot b = f.Pop();
                                Slot a = f.Pop();
                                f.Push(Slot.Int4(Ops.Compare((VCond)ins.A, a, b) ? 1 : 0));
                                break;
                            }
                            case VOp.Conv:
                                f.Push(Ops.Conv(f.Pop(), (VConv)ins.A, false, false));
                                break;
                            case VOp.ConvOvf:
                                f.Push(Ops.Conv(f.Pop(), (VConv)ins.A, true, false));
                                break;
                            case VOp.ConvOvfUn:
                                f.Push(Ops.Conv(f.Pop(), (VConv)ins.A, true, true));
                                break;

                            case VOp.Br:
                                ip = ins.A;
                                break;
                            case VOp.BrTrue:
                                if (Slot.Truthy(f.Pop())) ip = ins.A;
                                break;
                            case VOp.BrFalse:
                                if (!Slot.Truthy(f.Pop())) ip = ins.A;
                                break;
                            case VOp.BrCmp:
                            {
                                Slot b = f.Pop();
                                Slot a = f.Pop();
                                if (Ops.Compare((VCond)ins.A, a, b)) ip = ins.B;
                                break;
                            }
                            case VOp.Switch:
                            {
                                uint v = (uint)(int)f.Pop().I;
                                if (v < (uint)ins.T.Length) ip = ins.T[v];
                                break;
                            }
                            case VOp.Ret:
                                return m.HasReturn ? f.Pop() : default(Slot);
                            case VOp.Leave:
                            {
                                int target = ins.A;
                                Clause[] cl = m.Clauses;
                                for (int k = 0; k < cl.Length; k++)
                                {
                                    Clause c = cl[k];
                                    if (c.IsCatch || !Covers(c, opIp) || Covers(c, target)) continue;
                                    f.Sp = 0;
                                    searchFrom = k + 1;   // if this finally throws, dispatch resumes after clause k
                                    Run(f, c.HandlerStart, true);
                                    searchFrom = 0;
                                }
                                f.Sp = 0;
                                ip = target;
                                break;
                            }
                            case VOp.EndFinally:
                                if (!inFinally) throw Ops.Bad("endfinally outside finally");
                                return default(Slot);
                            case VOp.Throw:
                            {
                                object o = f.Pop().O;
                                if (o == null) throw new NullReferenceException();
                                Exception e = o as Exception;
                                if (e == null) throw new InvalidCastException();
                                throw e;
                            }
                            case VOp.Rethrow:
                            {
                                Exception target = null;
                                Clause[] cl = m.Clauses;
                                for (int k = 0; k < cl.Length; k++)
                                {
                                    if (cl[k].IsCatch && cl[k].HandlerStart <= opIp && opIp < cl[k].HandlerEnd)
                                    {
                                        target = f.HandlerExc[k];
                                        break;
                                    }
                                }
                                if (target == null) throw Ops.Bad("rethrow outside a catch handler");
                                ExceptionDispatchInfo.Capture(target).Throw();
                                break;
                            }

                            case VOp.NewArr:
                                Invoke(f, SiteFor(ins, m));
                                break;
                            case VOp.LdLen:
                            {
                                Slot a = f.Pop();
                                if (a.O == null) throw new NullReferenceException();
                                Array arr = a.O as Array;
                                if (arr == null) throw new InvalidCastException();
                                f.Push(Slot.Int8(arr.Length));
                                break;
                            }
                            case VOp.LdElem:
                            case VOp.StElem:
                            case VOp.LdFld:
                            case VOp.StFld:
                            case VOp.LdSFld:
                            case VOp.StSFld:
                            case VOp.Call:
                            case VOp.CallVirt:
                                Invoke(f, SiteFor(ins, m));
                                break;
                            case VOp.NewObj:
                            {
                                ConstructorInfo ci = (ConstructorInfo)m.Refs[ins.A];
                                if (typeof(Delegate).IsAssignableFrom(ci.DeclaringType))
                                {
                                    Slot fp = f.Pop();
                                    Slot target = f.Pop();
                                    FnPtr p = fp.O as FnPtr;
                                    if (p == null) throw Ops.Bad("delegate constructor without a method pointer");
                                    f.Push(Slot.Ref(Sites.MakeDelegate(ci.DeclaringType, target.O, p.Method)));
                                }
                                else
                                {
                                    Invoke(f, SiteFor(ins, m));
                                }
                                break;
                            }
                            case VOp.Box:
                            {
                                Slot v = f.Pop();
                                f.Push(Slot.Ref(Slot.ToBoxed(v, (Type)m.Refs[ins.A])));
                                break;
                            }
                            case VOp.UnboxAny:
                            {
                                Type t = (Type)m.Refs[ins.A];
                                object o = f.Pop().O;
                                if (o == null)
                                {
                                    if (t.IsValueType) throw new NullReferenceException();
                                    f.Push(Slot.Ref(null));
                                    break;
                                }
                                if (!t.IsInstanceOfType(o))
                                {
                                    // unbox.any of a value type fails with the unbox message; of a reference type it is a castclass.
                                    throw t.IsValueType ? new InvalidCastException() : CastFailure(o, t);
                                }
                                f.Push(Slot.FromTyped(o, t));
                                break;
                            }
                            case VOp.CastClass:
                            {
                                Type t = (Type)m.Refs[ins.A];
                                object o = f.Pop().O;
                                if (o != null && !t.IsInstanceOfType(o)) throw CastFailure(o, t);
                                f.Push(Slot.Ref(o));
                                break;
                            }
                            case VOp.IsInst:
                            {
                                Type t = (Type)m.Refs[ins.A];
                                object o = f.Pop().O;
                                f.Push(Slot.Ref(o != null && t.IsInstanceOfType(o) ? o : null));
                                break;
                            }
                            case VOp.LdToken:
                            {
                                object r = m.Refs[ins.A];
                                object handle;
                                if (r is Type rt) handle = rt.TypeHandle;
                                else if (r is FieldInfo rf) handle = rf.FieldHandle;
                                else handle = ((MethodBase)r).MethodHandle;
                                f.Push(Slot.Ref(handle));
                                break;
                            }
                            case VOp.LdFtn:
                                f.Push(Slot.Ref(new FnPtr((MethodBase)m.Refs[ins.A])));
                                break;
                            case VOp.LdVirtFtn:
                            {
                                object o = f.Pop().O;
                                if (o == null) throw new NullReferenceException();
                                MethodBase impl = Sites.ResolveVirtual(o.GetType(), (MethodBase)m.Refs[ins.A]);
                                f.Push(Slot.Ref(new FnPtr(impl)));
                                break;
                            }

                            default:
                                throw Ops.Bad("unknown opcode " + ins.Op);
                        }
                    }
                }
                catch (Exception ex)
                {
                    pending = ex;
                }
                // Dispatch happens outside the catch block. Handle returns the handler index or throws.
                ip = Handle(f, pending, opIp, searchFrom);
                searchFrom = 0;
            }
        }

        /// Finds the handler for exception ex raised at instruction opIp, scanning from clause index start.
        /// Two passes, as in ECMA-335 I.12.4.2.5 (the CLR's order): first the catch clause is chosen for the
        /// original exception, with no finally run yet; then the covering finally clauses inside that range run.
        /// If a finally throws, its exception replaces the old one and the search resumes after that finally.
        /// Returns the handler's instruction index, or rethrows when no catch clause takes the exception.
        private static int Handle(Frame f, Exception ex, int opIp, int start)
        {
            Exception cur = ex;
            Clause[] cl = f.M.Clauses;
            int from = start;
            while (true)
            {
                int catchK = -1;
                for (int k = from; k < cl.Length; k++)
                {
                    Clause c = cl[k];
                    if (c.IsCatch && Covers(c, opIp) && c.CatchType.IsInstanceOfType(cur))
                    {
                        catchK = k;
                        break;
                    }
                }

                int limit = catchK < 0 ? cl.Length : catchK;
                int resumeAt = -1;
                for (int k = from; k < limit; k++)
                {
                    Clause c = cl[k];
                    if (c.IsCatch || !Covers(c, opIp)) continue;
                    f.Sp = 0;
                    try
                    {
                        Run(f, c.HandlerStart, true);
                    }
                    catch (Exception e2)
                    {
                        cur = e2;          // the finally threw: this exception is now the one being dispatched
                        resumeAt = k + 1;  // clauses inside finally k were already passed
                        break;
                    }
                }
                if (resumeAt >= 0)
                {
                    from = resumeAt;
                    continue;
                }

                if (catchK < 0)
                {
                    ExceptionDispatchInfo.Capture(cur).Throw();
                    return -1;   // not reached
                }
                f.HandlerExc[catchK] = cur;
                f.Sp = 0;
                f.Push(Slot.Ref(cur));
                return cl[catchK].HandlerStart;
            }
        }

        /// The same message the CLR gives for a failed castclass (checked against the plain run in benchmark B01).
        private static InvalidCastException CastFailure(object o, Type t)
        {
            return new InvalidCastException("Unable to cast object of type '" + o.GetType().ToString() + "' to type '" + t.ToString() + "'.");
        }

        private static bool Covers(Clause c, int ip)
        {
            return c.TryStart <= ip && ip < c.TryEnd;
        }

        private static void Invoke(Frame f, CallSite cs)
        {
            Type[] types = cs.Args;
            object[] a = new object[types.Length];
            for (int i = types.Length - 1; i >= 0; i--) a[i] = Slot.ToBoxed(f.Pop(), types[i]);
            object r = cs.Fn(a);
            if (cs.Result != null) f.Push(Slot.FromTyped(r, cs.Result));
        }

        private static CallSite SiteFor(Ins ins, VmMethod m)
        {
            if (ins.Site != null) return ins.Site;
            object r = m.Refs[ins.A];
            CallSite cs;
            switch (ins.Op)
            {
                case VOp.NewArr: cs = Sites.NewArr((Type)r); break;
                case VOp.LdElem: cs = Sites.LdElem((Type)r); break;
                case VOp.StElem: cs = Sites.StElem((Type)r); break;
                case VOp.LdFld: cs = Sites.LdFld((FieldInfo)r); break;
                case VOp.StFld: cs = Sites.StFld((FieldInfo)r); break;
                case VOp.LdSFld: cs = Sites.LdSFld((FieldInfo)r); break;
                case VOp.StSFld: cs = Sites.StSFld((FieldInfo)r); break;
                case VOp.Call: cs = Sites.Method((MethodBase)r, false); break;
                case VOp.CallVirt: cs = Sites.Method((MethodBase)r, true); break;
                case VOp.NewObj: cs = Sites.NewObj((ConstructorInfo)r); break;
                default: throw Ops.Bad("no site for " + ins.Op);
            }
            ins.Site = cs;
            return cs;
        }
    }
}
