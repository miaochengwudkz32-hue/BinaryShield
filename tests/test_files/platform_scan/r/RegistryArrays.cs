// platform_scan 基准 R-7 至 R-11 的测试输入（编译成 RegistryArrays.dll）：数组、ref/out 参数、多维数组、泛型实例、泛型方法的类型参数。
using System;
using System.Collections.Generic;
using Microsoft.Win32;

namespace Fix.R.Collections
{
    public static class Arrays
    {
        // R1，方法签名中的数组元素类型：RegistryKey[] 参数
        public static void ArrParam(RegistryKey[] x) { }

        // R1，方法签名中的 ref 参数：ref RegistryKey
        public static void RefParam(ref RegistryKey k) { }

        // R1，方法签名中的 out 参数：out RegistryKey
        public static void OutParam(out RegistryKey k) { k = null; }

        // R1，返回类型是数组：RegistryKey[]
        public static RegistryKey[] ArrRet() { return null; }

        // R1，多维数组：RegistryKey[,]
        public static void MultiArr(RegistryKey[,] x) { }

        // R1，泛型实例的数组：List<RegistryKey>[]
        public static void ListArrParam(List<RegistryKey>[] x) { }

        // R1，方法体中的 typeof(RegistryKey[])
        public static void TypeOfArr() { Type t = typeof(RegistryKey[]); GC.KeepAlive(t); }

        // R1，方法体中的 new RegistryKey[1]
        public static void NewArr() { RegistryKey[] a = new RegistryKey[1]; GC.KeepAlive(a); }
    }

    public static class Generics
    {
        public static void GenM<T>(T x) { }

        // R1，泛型方法的类型参数：GenM<RegistryKey>
        public static void GenCall() { GenM<RegistryKey>(null); }

        // 不列出：GenM<int>，类型参数不是注册表类型
        public static void GenCallPlain() { GenM<int>(0); }

        // 不列出：typeof(int[])，元素类型是 int
        public static void Plain(int[] x) { Type t = typeof(int[]); GC.KeepAlive(t); }
    }
}
