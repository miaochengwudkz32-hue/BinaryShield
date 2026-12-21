using System;
using System.Collections.Generic;
using System.Reflection;
using System.Reflection.Emit;

namespace BsVm.Runtime
{
    /// Call sites. Each one is a DynamicMethod that takes boxed arguments in an object[] and performs the
    /// operation directly, so exceptions from the target propagate unwrapped (no MethodInfo.Invoke).
    internal static class Sites
    {
        private static readonly Type FuncType = typeof(Func<object[], object>);

        private static DynamicMethod NewDm(string name)
        {
            return new DynamicMethod(name, typeof(object), new[] { typeof(object[]) }, typeof(Sites).Module, true);
        }

        private static void LoadArg(ILGenerator il, int slot)
        {
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldc_I4, slot);
            il.Emit(OpCodes.Ldelem_Ref);
        }

        private static void CastTo(ILGenerator il, Type t)
        {
            if (t.IsValueType) il.Emit(OpCodes.Unbox_Any, t);
            else if (t != typeof(object)) il.Emit(OpCodes.Castclass, t);
        }

        private static void BoxIf(ILGenerator il, Type t)
        {
            if (t != typeof(void) && t.IsValueType) il.Emit(OpCodes.Box, t);
        }

        private static CallSite Finish(DynamicMethod dm, Type[] args, Type result)
        {
            return new CallSite
            {
                Fn = (Func<object[], object>)dm.CreateDelegate(FuncType),
                Args = args,
                Result = result,
            };
        }

        public static CallSite Method(MethodBase mb, bool virt)
        {
            bool isStatic = mb.IsStatic;
            List<Type> args = new List<Type>();
            if (!isStatic) args.Add(mb.DeclaringType);
            foreach (ParameterInfo p in mb.GetParameters()) args.Add(p.ParameterType);
            MethodInfo mi = mb as MethodInfo;
            Type ret = mi != null ? mi.ReturnType : typeof(void);

            DynamicMethod dm = NewDm("bsvm_call");
            ILGenerator il = dm.GetILGenerator();
            for (int i = 0; i < args.Count; i++)
            {
                LoadArg(il, i);
                CastTo(il, args[i]);
            }
            ConstructorInfo ci = mb as ConstructorInfo;
            if (ci != null) il.Emit(OpCodes.Call, ci);
            else if (virt && !isStatic) il.Emit(OpCodes.Callvirt, mi);
            else il.Emit(OpCodes.Call, mi);
            if (ret == typeof(void))
            {
                il.Emit(OpCodes.Ldnull);
            }
            else
            {
                BoxIf(il, ret);
            }
            il.Emit(OpCodes.Ret);
            return Finish(dm, args.ToArray(), ret == typeof(void) ? null : ret);
        }

        public static CallSite NewObj(ConstructorInfo ci)
        {
            List<Type> args = new List<Type>();
            foreach (ParameterInfo p in ci.GetParameters()) args.Add(p.ParameterType);
            DynamicMethod dm = NewDm("bsvm_new");
            ILGenerator il = dm.GetILGenerator();
            for (int i = 0; i < args.Count; i++)
            {
                LoadArg(il, i);
                CastTo(il, args[i]);
            }
            il.Emit(OpCodes.Newobj, ci);
            il.Emit(OpCodes.Ret);
            return Finish(dm, args.ToArray(), ci.DeclaringType);
        }

        public static CallSite NewArr(Type elem)
        {
            DynamicMethod dm = NewDm("bsvm_newarr");
            ILGenerator il = dm.GetILGenerator();
            LoadArg(il, 0);
            CastTo(il, typeof(int));
            il.Emit(OpCodes.Newarr, elem);
            il.Emit(OpCodes.Ret);
            return Finish(dm, new[] { typeof(int) }, elem.MakeArrayType());
        }

        public static CallSite LdElem(Type elem)
        {
            Type arr = elem.MakeArrayType();
            DynamicMethod dm = NewDm("bsvm_ldelem");
            ILGenerator il = dm.GetILGenerator();
            LoadArg(il, 0);
            CastTo(il, arr);
            LoadArg(il, 1);
            CastTo(il, typeof(int));
            il.Emit(OpCodes.Ldelem, elem);
            BoxIf(il, elem);
            il.Emit(OpCodes.Ret);
            return Finish(dm, new[] { typeof(object), typeof(int) }, elem);
        }

        public static CallSite StElem(Type elem)
        {
            Type arr = elem.MakeArrayType();
            DynamicMethod dm = NewDm("bsvm_stelem");
            ILGenerator il = dm.GetILGenerator();
            LoadArg(il, 0);
            CastTo(il, arr);
            LoadArg(il, 1);
            CastTo(il, typeof(int));
            LoadArg(il, 2);
            CastTo(il, elem);
            il.Emit(OpCodes.Stelem, elem);
            il.Emit(OpCodes.Ldnull);
            il.Emit(OpCodes.Ret);
            return Finish(dm, new[] { typeof(object), typeof(int), elem }, null);
        }

        public static CallSite LdFld(FieldInfo fi)
        {
            Type decl = fi.DeclaringType;
            DynamicMethod dm = NewDm("bsvm_ldfld");
            ILGenerator il = dm.GetILGenerator();
            LoadArg(il, 0);
            CastTo(il, decl);
            il.Emit(OpCodes.Ldfld, fi);
            BoxIf(il, fi.FieldType);
            il.Emit(OpCodes.Ret);
            return Finish(dm, new[] { decl }, fi.FieldType);
        }

        public static CallSite StFld(FieldInfo fi)
        {
            Type decl = fi.DeclaringType;
            if (decl.IsValueType) throw Ops.Bad("stfld on a value type (address-taking, excluded by the rewriter)");
            DynamicMethod dm = NewDm("bsvm_stfld");
            ILGenerator il = dm.GetILGenerator();
            LoadArg(il, 0);
            CastTo(il, decl);
            LoadArg(il, 1);
            CastTo(il, fi.FieldType);
            il.Emit(OpCodes.Stfld, fi);
            il.Emit(OpCodes.Ldnull);
            il.Emit(OpCodes.Ret);
            return Finish(dm, new[] { decl, fi.FieldType }, null);
        }

        public static CallSite LdSFld(FieldInfo fi)
        {
            DynamicMethod dm = NewDm("bsvm_ldsfld");
            ILGenerator il = dm.GetILGenerator();
            il.Emit(OpCodes.Ldsfld, fi);
            BoxIf(il, fi.FieldType);
            il.Emit(OpCodes.Ret);
            return Finish(dm, new Type[0], fi.FieldType);
        }

        public static CallSite StSFld(FieldInfo fi)
        {
            DynamicMethod dm = NewDm("bsvm_stsfld");
            ILGenerator il = dm.GetILGenerator();
            LoadArg(il, 0);
            CastTo(il, fi.FieldType);
            il.Emit(OpCodes.Stsfld, fi);
            il.Emit(OpCodes.Ldnull);
            il.Emit(OpCodes.Ret);
            return Finish(dm, new[] { fi.FieldType }, null);
        }

        /// newobj of a delegate type: target (null for static methods) and the method pointer.
        public static object MakeDelegate(Type delegateType, object target, MethodBase mb)
        {
            MethodInfo mi = mb as MethodInfo;
            if (mi == null) throw Ops.Bad("delegate over a constructor");
            if (target == null) return Delegate.CreateDelegate(delegateType, mi);
            return Delegate.CreateDelegate(delegateType, target, mi);
        }

        /// The method that ldvirtftn selects for an object of runtime type t. Interface methods go through the
        /// interface map (this also covers explicit implementations, whose names differ). Class methods: the
        /// most derived declaration in t's hierarchy whose base definition is the declared method's base
        /// definition (this handles `new` hiding, where a lookup by name and parameter types can be ambiguous).
        /// Generic methods (ldvirtftn on Method<T>): matched on the generic definition, and the selected
        /// implementation is instantiated with the same type arguments (spec 15.7).
        public static MethodBase ResolveVirtual(Type t, MethodBase declared)
        {
            MethodInfo dm = declared as MethodInfo;
            if (dm == null) return declared;   // constructors are not virtual
            Type owner = dm.DeclaringType;
            if (owner != null && owner.IsInterface)
            {
                MethodInfo key = Definition(dm);
                InterfaceMapping map = t.GetInterfaceMap(owner);
                for (int i = 0; i < map.InterfaceMethods.Length; i++)
                {
                    if (map.InterfaceMethods[i].Equals(key)) return Instantiate(map.TargetMethods[i], dm);
                }
                throw Ops.Bad("interface method " + dm.Name + " is not implemented by " + t);
            }

            MethodInfo root = BaseOf(dm);
            for (Type c = t; c != null; c = c.BaseType)
            {
                foreach (MethodInfo mi in c.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.DeclaredOnly))
                {
                    if (BaseOf(mi).Equals(root)) return Instantiate(mi, dm);
                }
            }
            return declared;
        }

        /// The generic method definition of a generic method instance; the method itself otherwise.
        private static MethodInfo Definition(MethodInfo m)
        {
            return m.IsGenericMethod ? m.GetGenericMethodDefinition() : m;
        }

        /// Root of the override chain, taken on definitions, so that instances of a generic method compare equal.
        private static MethodInfo BaseOf(MethodInfo m)
        {
            return Definition(m).GetBaseDefinition();
        }

        /// The implementation with the type arguments of the declared method instance (identity for non-generic methods).
        private static MethodInfo Instantiate(MethodInfo impl, MethodInfo declared)
        {
            if (!declared.IsGenericMethod) return impl;
            return impl.MakeGenericMethod(declared.GetGenericArguments());
        }
    }
}
