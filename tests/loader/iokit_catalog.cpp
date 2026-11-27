// SPDX-License-Identifier: MIT
#include "../../src/platform/iokit.hpp"
#include "../../src/bridge/ipc.hpp"
#include "../../sdk/include/IOKit/IOReturn.h"
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <cstring>
#include <unistd.h>
namespace mine { uintptr_t iokit_symbol(const std::string &); }
static void check(bool value) { if(!value)throw std::runtime_error("IOKit catalog/port invariant failed"); }
static void write(const std::filesystem::path &path,const std::string &value) {
    std::filesystem::create_directories(path.parent_path());std::ofstream(path)<<value;
}
int main() {
    namespace fs=std::filesystem;using namespace mine;
    char directory[]="/tmp/mine-iokit-catalog-XXXXXX";check(mkdtemp(directory));fs::path root=directory;
    try {
        write(root/"class/block/diskA/size","16\n");write(root/"class/block/diskA/dev","8:0\n");
        write(root/"class/block/diskA1/size","4\n");write(root/"class/block/diskA1/dev","8:1\n");write(root/"class/block/diskA1/partition","1\n");
        write(root/"class/block/cdA/device/type","5\n");write(root/"class/block/cdA/size","7\n");
        write(root/"class/hwmon/hwmon0/name","applesmc\n");
        auto catalog=iokit_scan(root);check(catalog.size()==3);
        write(root/"class/hwmon/hwmon0/device/light","(22, 31)\n");catalog=iokit_scan(root);check(catalog.size()==4);
        auto next=reinterpret_cast<uint32_t (*)(uint32_t)>(iokit_symbol("_mine_host_iokit_next"));
        auto info=reinterpret_cast<int (*)(uint32_t,struct mine_iokit_info *)>(iokit_symbol("_mine_host_iokit_info"));
        auto conforms=reinterpret_cast<int (*)(uint32_t,const char *)>(iokit_symbol("_mine_host_iokit_conforms"));
        auto insert=reinterpret_cast<kern_return_t (*)(task_t,mach_port_t,mach_port_t,unsigned)>(ipc_symbol("_mine_host_mach_port_insert_right"));
        uint32_t iterator=0;check(iokit_iterator(catalog,"IOMedia",nullptr,&iterator)==0 && iterator);
        mach_port_type_t type=0;mach_port_urefs_t refs=0;
        check(ipc_type(iterator,&type)==0 && type==MACH_PORT_TYPE_SEND);
        check(ipc_refs(iterator,MACH_PORT_RIGHT_RECEIVE,&refs)==0 && refs==0);
        check(insert(current_task_port,iterator,iterator,MACH_MSG_TYPE_COPY_SEND)==0);
        check(ipc_refs(iterator,MACH_PORT_RIGHT_SEND,&refs)==0 && refs==2);
        check(ipc_drop_send(iterator)==0 && conforms(iterator,"IOUserIterator"));
        size_t count=0;uint32_t disk=0;
        for(uint32_t service;(service=next(iterator));){
            ++count;struct mine_iokit_info value={};check(info(service,&value)==0 && conforms(service,"IOMedia"));
            if(!std::strcmp(value.bsd_name,"diskA")){check(value.size==8192 && value.major==8 && value.minor==0);disk=service;}
            else {
                if(!std::strcmp(value.bsd_name,"diskA1"))check((value.flags&MINE_IOKIT_PARTITION) && value.size==2048);
                else check(conforms(service,"IOCDMedia"));
                check(ipc_drop_send(service)==0);
            }
        }
        check(count==3 && disk && !next(iterator));check(ipc_drop_send(iterator)==0);
        check(ipc_type(iterator,&type)==KERN_INVALID_NAME);struct mine_iokit_info value={};check(info(disk,&value)==0);
        check(ipc_drop_send(disk)==0 && info(disk,&value)==KERN_INVALID_NAME);
        check(iokit_iterator(catalog,nullptr,"diskA1",&iterator)==0);disk=next(iterator);check(disk && !next(iterator));
        check(ipc_drop_send(disk)==0 && ipc_drop_send(iterator)==0);
        check(iokit_iterator(catalog,"AppleLMUController",nullptr,&iterator)==0);disk=next(iterator);check(disk && !next(iterator));
        check(ipc_drop_send(disk)==0 && ipc_drop_send(iterator)==0);
        check(iokit_iterator(catalog,"NotRegistered",nullptr,&iterator)==0 && !next(iterator));check(ipc_drop_send(iterator)==0);
        // Port owners survive a last-right drop only while an operation is in flight.
        char domain,other;auto owner=std::make_shared<int>(9);std::weak_ptr<int> weak=owner;
        auto port=ipc_reference(&domain,owner);owner.reset();auto operation=ipc_owner(port,&domain);
        check(operation && !ipc_owner(port,&other));check(ipc_drop_send(port)==0 && !weak.expired());operation.reset();check(weak.expired());
        fs::remove_all(root);
        std::cout<<"iokit-catalog:sysfs disk partitions optical ambient matching and Mach send-right lifetime\n";
    }catch(...){fs::remove_all(root);throw;}
}
