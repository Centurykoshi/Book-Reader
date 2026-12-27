"""Isolated new native-auth Win32 overlay. Run only for approved auth test build."""
from pathlib import Path
import sys
def apply(root: Path):
    root=root.resolve()
    runner=root/'runner'
    here=Path(__file__).parent
    source=runner/'flutter_window.cpp'; cmake=runner/'CMakeLists.txt'
    a=source.read_text(); b=cmake.read_text()
    old='  RegisterPlugins(flutter_controller_->engine());'
    define='  RegisterLumaNativeAuth(flutter_controller_->engine()->messenger());'
    anchor='"flutter_window.cpp"'
    if a.count(old)!=1 or b.count(anchor)!=1:
        raise ValueError('Unexpected generated native runner')
    if define not in a:
        a=a.replace('#include "flutter_window.h"','#include "flutter_window.h"\n#include "native_auth.h"').replace(old,old+'\n'+define)
    if '"native_auth.cpp"' not in b:
        b=b.replace(anchor,anchor+'\n  "native_auth.cpp"')
        b+='\n# Native auth browser and OS credential manager.\ntarget_link_libraries(${BINARY_NAME} PRIVATE Advapi32 Shell32)\n'
    for f in [source,cmake]:
        if f.is_symlink() or runner.resolve() not in f.resolve().parents:
            raise ValueError('Refusing external runner file')
    source.write_text(a); cmake.write_text(b)
    for name in ['native_auth.cpp','native_auth.h']:
        (runner/name).write_bytes((here/name).read_bytes())
if __name__=='__main__': apply(Path(sys.argv[1]))
