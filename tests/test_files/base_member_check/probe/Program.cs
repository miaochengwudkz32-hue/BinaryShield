using System;

namespace BmcProbe
{
    // 运行时复核（基准 R 组）。每个用例输出一行 CASE|<编号>|<状态>|<内容>，格式与 ctor_param_check 基准相同。
    // OK：正常返回，内容是返回值（get 为 ann，普通方法为 hi，set 为 ok）。
    // FAIL：抛出异常，内容是 exc:<异常类型名>。
    // INFO：只记录，不判定（B3、B4 的 get 与普通方法、B5、B6，以及 B4c 对照）。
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
