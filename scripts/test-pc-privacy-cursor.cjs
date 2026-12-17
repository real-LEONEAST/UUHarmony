'use strict';
// Run with DEVECO_HOME on Windows. Exercise the actual bridge and filter code without a device.
const fs=require('node:fs'),path=require('node:path'),{execFileSync}=require('node:child_process');
const engine=fs.readFileSync('host-rust/src/ohos/engine.cc','utf8');
const bridge=fs.readFileSync('entry/src/main/cpp/pc_host/bridge.cc','utf8');
const filter=engine.slice(engine.indexOf('extern "C" uint32_t uu_media_capture_generation() {'),engine.indexOf('extern "C" uint64_t uu_media_output_size() {'));
const policy=bridge.match(/const bool show_cursor = .*?;/)[0];
const dir=fs.mkdtempSync(path.resolve('.build/cursor-'));
fs.writeFileSync(path.join(dir,'test.cc'),`
using int32_t=int; using uint32_t=unsigned;
namespace std { struct mutex{}; template<class T> struct lock_guard { lock_guard(T&){} }; }
std::mutex api_mutex;
struct Atomic { unsigned v; unsigned load(){return v;} operator unsigned(){return v;}
 void operator=(int value){v=value;} } capture_generation{17},media_stopping{0},privacy_window{0};
int capture=1,windowId=0,calls=0,error=0;
bool capture_show_cursor=false,embedded=true;
int uu_media_state(){return 0;}
#define OH_SCREEN_CAPTURE_STATE_STARTED 0
#define OH_LOG_Print(...)
int* OH_AVScreenCapture_CreateContentFilter(){windowId=0;return &windowId;}
int OH_AVScreenCapture_ContentFilter_AddWindowContent(int* filter,int* id,int count){*filter=*id;return count!=1;}
int OH_AVScreenCapture_ExcludeContent(int,int*){embedded=true;return error==1;}
void OH_AVScreenCapture_ReleaseContentFilter(int*){}
int OH_AVScreenCapture_ShowCursor(int,bool value){calls++;embedded=value;return error==2;}
${filter}
#define CHECK(test) if(!(test)) return __LINE__
extern "C" int main(){
 auto set=uu_media_privacy_window;
 for(int i=0;i<8;i++){
   bool primary=i&1;
   auto uu_host_capture_requests=[i](){return (i>>1)&1;};
   auto uu_host_wants_embedded_cursor=[i](){return (i&4)!=0;};
   ${policy}
   CHECK(show_cursor==(i==6));
   capture_show_cursor=show_cursor;
   CHECK(!set(42,17)&&windowId==42&&embedded==show_cursor);
   CHECK(!set(0,16)&&privacy_window==42);
   CHECK(!set(0,17)&&!windowId&&embedded==show_cursor);
 }
 CHECK(calls==16);
 error=1;CHECK(set(42,17)!=0&&!privacy_window&&calls==16);
 error=2;CHECK(!set(42,17)&&privacy_window==42&&calls==17);
 CHECK(!set(0,17)&&!privacy_window&&calls==18);
 return 0;
}`);
const bin=path.join(process.env.DEVECO_HOME,'sdk/default/openharmony/native/llvm/bin');
execFileSync(path.join(bin,'clang++.exe'),['--target=x86_64-pc-windows-msvc','-fno-exceptions','-fno-stack-protector','-c','test.cc','-o','test.obj'],{cwd:dir});
execFileSync(path.join(bin,'lld-link.exe'),['/entry:main','/nodefaultlib','/subsystem:console','test.obj','/out:test.exe'],{cwd:dir});
execFileSync(path.join(dir,'test.exe'));
console.log('PASS cursor policy, filter transitions, stale generation, filter and cursor errors');
