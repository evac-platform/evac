# Evidence storage

From Scout 1.1.1.2, default standalone evidence folders live one level below
`EvacEvidence`. For the usual drive-root repository layout:

```text
<selected drive>\
  EvacEvidence\
    PrimeAnalytics\
    PrimeRestore\<operation UUID>\
    EvacVhdxDiagnostics\
  EvacImages\
  EvacVhdxCaptures\
```

Analytics and the portable VHDX diagnostic kit use the explicitly selected
report drive. Restore diagnostics, DISM logs, scratch and journals use
`<repository-parent>\EvacEvidence\PrimeRestore\<operation UUID>` on the
repository disk, outside published image sets. Custom repositories retain this
repository-parent relationship. Explicit manual analytics destinations remain
supported.

Capture folders remain at their existing top-level defaults. Capture-bound
metadata, manifests, verification records and the VHDX event journal remain
inside their capture folders so the evidence stays with the corresponding image.
The restore/deployment marker inside the restored Windows volume also retains
its existing location; it is part of verifying that installation.

Existing folders are preserved. The updated defaults apply to new operations;
they do not automatically migrate old evidence, rewrite saved plans or relocate
captures. A pending restore plan must be recreated against fresh discovery.
Historical qualification documents retain the paths used by their builds.
