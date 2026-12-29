using System;

namespace BmcProbe
{
    // 运行时复核（基准 R 组）。每个用例输出一行 CASE|<编号>|<状态>|<内容>，格式与 ctor_param_check 基准相同。
    // OK：正常返回，内容是返回值（get 为 ann，普通方法为 hi，set 为 ok）。
    // FAIL：抛出异常，内容是 exc:<异常类型名>。
    // INFO：只记录，不判定（B3、B4 的 get 与普通方法、B5、B6、B4c 对照、B4d 与 B4e 对照，以及 D11 和补测的 OV、GN、IF、NC 组，VC 是补测的对照）。
    public static class Program
    {
        public static int Main(string[] args)
        {
            Run("B1-get-int", () => OuterBaseAccess.ReadIntBaseGet(), false);
            Run("B1-method-int", () => OuterBaseAccess.CallIntBaseGreet(), false);
            Run("B1-get-prot", () => OuterBaseAccess.ReadProtBaseGet(), false);
            Run("B1-method-prot", () => OuterBaseAccess.CallProtBaseGreet(), false);
            Run("B1-get-pi", () => OuterBaseAccess.ReadPIBaseGet(), false);
            Run("B1-method-pi", () => OuterBaseAccess.CallPIBaseGreet(), false);

            Run("B2-set-int-direct", () => Done(OuterBaseSet.SetIDirect()), false);
            Run("B2-set-int-der", () => Done(OuterBaseSet.SetIViaDer()), false);
            Run("B2-set-prot-direct", () => Done(OuterBaseSet.SetPDirect()), false);
            Run("B2-set-prot-der", () => Done(OuterBaseSet.SetPViaDer()), false);
            Run("B2-set-pi-direct", () => Done(OuterBaseSet.SetPIDirect()), false);
            Run("B2-set-pi-der", () => Done(OuterBaseSet.SetPIViaDer()), false);

            Run("B3-base-call", () => OuterBaseCall.CallViaBase(), true);

            Run("B4-main-get-int-der", () => MainSide.GetIntDerName(), true);
            Run("B4-main-method-int-der", () => MainSide.CallIntDerGreet(), true);
            Run("B4-main-get-pi-der", () => MainSide.GetPIDerName(), true);
            Run("B4-main-method-pi-der", () => MainSide.CallPIDerGreet(), true);
            Run("B4-main-set-int-der", () => Done(MainSide.SetIntDer()), false);
            Run("B4-main-set-pi-der", () => Done(MainSide.SetPIDer()), false);

            Run("B5-top-get", () => OuterTop.ReadTopGet(), true);
            Run("B5-top-method", () => OuterTop.CallTopGreet(), true);

            Run("B6-pubnested-get", () => OuterPub.ReadPubGet(), true);
            Run("B6-pubnested-method", () => OuterPub.CallPubGreet(), true);

            // B4c 对照（第一次运行后加入，只记录）：与 B4 的 get、set 相同的访问，但调用方是 Program 类中的公开方法（Program 与 Main 同类）。
            Run("B4c-prog-get-int-der", () => ProgramGetIntDer(), true);
            Run("B4c-prog-set-int-der", () => Done(ProgramSetIntDer()), true);
            Run("B4c-prog-set-pi-der", () => Done(ProgramSetPIDer()), true);

            // B4d 对照（第一次运行后加入，只记录）：调用方类型是 internal 的 InternalSide（早先的规则要求调用方类型公开）。
            Run("B4d-internal-type-get-int-der", () => InternalSide.GetIntDerName(), true);
            Run("B4d-internal-type-set-int-der", () => Done(InternalSide.SetIntDer()), true);
            Run("B4d-internal-type-set-pi-der", () => Done(InternalSide.SetPIDer()), true);

            // B4e 对照（第一次运行后加入，只记录）：与 ctor_param_check 的 S-I-4、S-PI-4 相同的写法。set 写在 lambda 里，lambda 写在 Main 中，不经过任何命名方法。
            Run("B4e-lambda-get-int-der", () => new OuterBaseAccess.IntDer().Name, true);
            Run("B4e-lambda-set-int-der", () => Done(new OuterBaseSet.ISetDer { Name = "ann" }), true);
            Run("B4e-lambda-set-pi-der", () => Done(new OuterBaseSet.PISetDer { Name = "ann" }), true);
            // D11（2026-12-29 加入，只记录）：派生类内的调用、嵌套派生类，以及基类自己的方法（调用方是 N 本身）。
            Run("D11-der-int-method", () => OuterSelf.IDerMethod(), true);
            Run("D11-der-int-get", () => OuterSelf.IDerGet(), true);
            Run("D11-der-int-set", () => OuterSelf.IDerSet(), true);
            Run("D11-der-prot-method", () => OuterSelf.PDerMethod(), true);
            Run("D11-der-prot-get", () => OuterSelf.PDerGet(), true);
            Run("D11-der-prot-set", () => OuterSelf.PDerSet(), true);
            Run("D11-der-pi-method", () => OuterSelf.PIDerMethod(), true);
            Run("D11-der-pi-get", () => OuterSelf.PIDerGet(), true);
            Run("D11-der-pi-set", () => OuterSelf.PIDerSet(), true);
            Run("D11-nest-int-method", () => OuterNested.INestMethod(), true);
            Run("D11-nest-int-get", () => OuterNested.INestGet(), true);
            Run("D11-nest-int-set", () => OuterNested.INestSet(), true);
            Run("D11-nest-prot-method", () => OuterNested.PNestMethod(), true);
            Run("D11-nest-prot-get", () => OuterNested.PNestGet(), true);
            Run("D11-nest-prot-set", () => OuterNested.PNestSet(), true);
            Run("D11-nest-pi-method", () => OuterNested.PINestMethod(), true);
            Run("D11-nest-pi-get", () => OuterNested.PINestGet(), true);
            Run("D11-nest-pi-set", () => OuterNested.PINestSet(), true);
            Run("D11-self-int-method", () => OuterSelf.IBaseSelfMethod(), true);
            Run("D11-self-int-get", () => OuterSelf.IBaseSelfGet(), true);
            Run("D11-self-int-set", () => OuterSelf.IBaseSelfSet(), true);
            Run("D11-self-prot-method", () => OuterSelf.PBaseSelfMethod(), true);
            Run("D11-self-prot-get", () => OuterSelf.PBaseSelfGet(), true);
            Run("D11-self-prot-set", () => OuterSelf.PBaseSelfSet(), true);
            Run("D11-self-pi-method", () => OuterSelf.PIBaseSelfMethod(), true);
            Run("D11-self-pi-get", () => OuterSelf.PIBaseSelfGet(), true);
            Run("D11-self-pi-set", () => OuterSelf.PIBaseSelfSet(), true);
            // D11（派生类入口）：从内部派生类 IDer 的方法进入，基类方法体内的自调用是要测的调用。
            Run("D11-selfvia-int-method", () => OuterSelf.IDerCallSelfMethod(), true);
            Run("D11-selfvia-int-get", () => OuterSelf.IDerCallSelfGet(), true);
            Run("D11-selfvia-int-set", () => OuterSelf.IDerCallSelfSet(), true);
            // 补测（2026-12-29 加入，只记录）：覆写、泛型、接口、非派生的嵌套调用方。
            Run("OV-get-der", () => OuterOverride.OvGetDer(), true);
            Run("OV-method-der", () => OuterOverride.OvMethodDer(), true);
            Run("OV-get-base", () => OuterOverride.OvGetBase(), true);
            Run("OV-method-base", () => OuterOverride.OvMethodBase(), true);
            Run("OV-method-prot-base", () => OuterOverride.OvMethodProtBase(), true);
            Run("GN-get-der", () => OuterGeneric.GnGetDer(), true);
            Run("GN-method-der", () => OuterGeneric.GnMethodDer(), true);
            Run("GN-set-der", () => OuterGeneric.GnSetDer(), true);
            Run("GN-get-direct", () => OuterGeneric.GnGetDirect(), true);
            Run("GN-method-direct", () => OuterGeneric.GnMethodDirect(), true);
            Run("GN-method-prot-der", () => OuterGeneric.GnMethodProtDer(), true);
            Run("IF-method-iface", () => OuterInterface.IfMethodIface(), true);
            Run("IF-get-iface", () => OuterInterface.IfGetIface(), true);
            Run("IF-method-impl", () => OuterInterface.IfMethodImpl(), true);
            Run("NC-get-helper", () => OuterNonDerived.NcReadNameHelper(), true);
            Run("NC-method-helper", () => OuterNonDerived.NcCallGreetHelper(), true);
            Run("NC-get-helper-der", () => OuterNonDerived.NcReadDerNameHelper(), true);
            Run("NC-method-prot-helper", () => OuterNonDerived.NcCallGreetProtHelper(), true);
            // 对照（2026-12-29 加入，只记录）：非基类的虚成员。
            Run("VC-method-virt", () => OuterVirtual.VMethod(), true);
            Run("VC-get-virt", () => OuterVirtual.VGet(), true);
            return 0;
        }

        public static object ProgramGetIntDer()
        {
            return new OuterBaseAccess.IntDer().Name;
        }

        public static object ProgramSetIntDer()
        {
            return new OuterBaseSet.ISetDer { Name = "ann" };
        }

        public static object ProgramSetPIDer()
        {
            return new OuterBaseSet.PISetDer { Name = "ann" };
        }

        // set 方法返回设置过的对象；这里只报告是否创建成功，避免把混淆后的类型名打印出来。
        private static object Done(object instance)
        {
            return instance == null ? "null" : "ok";
        }

        private static void Run(string id, Func<object> body, bool info)
        {
            string status = info ? "INFO" : "OK";
            string detail;
            try
            {
                object value = body();
                detail = value == null ? "null" : value.ToString();
            }
            catch (Exception e)
            {
                status = info ? "INFO" : "FAIL";
                detail = "exc:" + e.GetType().Name;
            }
            Console.WriteLine("CASE|" + id + "|" + status + "|" + detail);
        }
    }
}
