// base_member_check 基准 B10 用的 IL 读取程序（只读，依赖 dnlib 4.5.0，与 module_1a 相同）。
// 每行输出一个 call 或 callvirt 指令：
//   CALL|<调用方 类型::方法>|<指令>|<MemberRef 或 MethodDef>|<引用中的父类型>|<成员名>|<真正声明的类型>
// "真正声明的类型"通过 MemberRef.ResolveMethod() 找到定义处得到。
using System;
using dnlib.DotNet;
using dnlib.DotNet.Emit;

namespace IlRef
{
    public static class Program
    {
        public static int Main(string[] args)
        {
            if (args.Length != 1)
            {
                return 64;
            }
            using (ModuleDefMD module = ModuleDefMD.Load(args[0]))
            {
                foreach (TypeDef type in module.GetTypes())
                {
                    foreach (MethodDef method in type.Methods)
                    {
                        if (!method.HasBody)
                        {
                            continue;
                        }
                        foreach (Instruction ins in method.Body.Instructions)
                        {
                            if (ins.OpCode != OpCodes.Call && ins.OpCode != OpCodes.Callvirt)
                            {
                                continue;
                            }
                            IMethod target = ins.Operand as IMethod;
                            if (target == null)
                            {
                                continue;
                            }
                            MemberRef memberRef = target as MemberRef;
                            string kind = memberRef != null ? "MemberRef" : "MethodDef";
                            string parent = target.DeclaringType != null ? target.DeclaringType.FullName : "?";
                            MethodDef def = memberRef != null ? memberRef.ResolveMethod() : target as MethodDef;
                            string declared = (def != null && def.DeclaringType != null) ? def.DeclaringType.FullName : "UNRESOLVED";
                            Console.WriteLine("CALL|" + type.FullName + "::" + method.Name + "|" + ins.OpCode.Name + "|" + kind + "|" + parent + "|" + target.Name + "|" + declared);
                        }
                    }
                }
            }
            return 0;
        }
    }
}
