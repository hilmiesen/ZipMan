# Bazı Command Line Tools kurulumlarında SwiftBridging iki kez tanımlıdır;
# eski dosyayı sisteme dokunmadan, yalnızca derleme sırasında boş gösterir.
zswiftc() {
  local inc=/Library/Developer/CommandLineTools/usr/include/swift vfs=$1; shift
  local -a extra
  if [[ -f $inc/module.modulemap && -f $inc/bridging.modulemap ]]; then
    : > $vfs/empty.modulemap
    print -r -- "{\"version\":0,\"roots\":[{\"type\":\"file\",\"name\":\"$inc/module.modulemap\",\"external-contents\":\"$vfs/empty.modulemap\"}]}" > $vfs/vfs.yaml
    extra=(-vfsoverlay $vfs/vfs.yaml -Xcc -ivfsoverlay -Xcc $vfs/vfs.yaml)
  fi
  swiftc -swift-version 5 -module-cache-path $vfs/cache $extra "$@"
}
