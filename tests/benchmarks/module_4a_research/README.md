# Module 4A STEP 3 research code (not part of the product)

Verification code for STEP 3 (spec.md section 14). Kept for reproducibility.

- `Program.cs` dispatches modes: `rt`, `scan`, `ilcmp`, `ildiff`, `ilname`, `tokdiff`, `ilshow`, `us`, `dyn`, `box`.
- `Rt.cs`: AsmResolver round trip, structure and IL comparison.
- `UsExp.cs`: #US residue experiment.
- `DynExp.cs`: DynamicMethod exception behaviour.
- `BoxCheck.cs`: boxed primitive ToString / GetHashCode / Equals equivalence (D13 (b)).

Build: `dotnet build -c Release -o out` (needs AsmResolver.DotNet 6.1.0 from NuGet).
