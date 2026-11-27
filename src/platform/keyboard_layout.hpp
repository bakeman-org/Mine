// SPDX-License-Identifier: MIT -- XKB keymaps and Compose to Unicode key-layout tables.
#pragma once
#include "../../sdk/include/mine/keyboard_abi.h"
#include "../../sdk/include/CoreServices/UnicodeUtilities.h"
#include <xkbcommon/xkbcommon.h>
#include <xkbcommon/xkbcommon-compose.h>
#include <xkbcommon/xkbcommon-keysyms.h>
#include <array>
#include <algorithm>
#include <cstring>
#include <cstdlib>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>
namespace mine::keyboard_layout {
struct Layout {std::string name;std::vector<uint8_t> data;uint32_t flags=0;};
inline bool utf16(const char *text,size_t bytes,std::vector<uint16_t>&out){
 for(size_t n=0;n<bytes;){uint32_t c=(uint8_t)text[n++];unsigned extra=0;uint32_t least=0;
  if(c<0x80){}else if((c&0xe0)==0xc0){c&=31;extra=1;least=0x80;}else if((c&0xf0)==0xe0){c&=15;extra=2;least=0x800;}else if((c&0xf8)==0xf0){c&=7;extra=3;least=0x10000;}else return false;
  if(n+extra>bytes)return false;for(unsigned i=0;i<extra;i++){uint8_t d=text[n++];if((d&0xc0)!=0x80)return false;c=(c<<6)|(d&63);}
  if(c<least||c>0x10ffff||(c>=0xd800&&c<=0xdfff))return false;
  if(c<0x10000)out.push_back(c);else{c-=0x10000;out.push_back(0xd800+(c>>10));out.push_back(0xdc00+(c&1023));}
 }return true;
}
template<class T>uint32_t append(std::vector<uint8_t>&v,const T&item){uint32_t n=v.size();v.resize(n+sizeof(item));std::memcpy(v.data()+n,&item,sizeof(item));return n;}
template<class T>void store(std::vector<uint8_t>&v,uint32_t n,const T&item){std::memcpy(v.data()+n,&item,sizeof(item));}
inline xkb_compose_table *composeTable(xkb_context *context) {
    const char *locale = nullptr;
    for (const char *key : {"LC_ALL","LC_CTYPE","LANG"}) {
        const char *value = std::getenv(key);
        if (value && *value) { locale = value; break; }
    }
    auto *table = xkb_compose_table_new_from_locale(context,locale ? locale : "C.UTF-8",XKB_COMPOSE_COMPILE_NO_FLAGS);
    if (!table) table=xkb_compose_table_new_from_locale(context,"C.UTF-8",XKB_COMPOSE_COMPILE_NO_FLAGS);
    return table;
}

inline bool composeKey(xkb_keysym_t symbol) {
    if (symbol == XKB_KEY_Multi_key) return true;
    if (symbol < 0xfe50 || symbol > 0xfe93) return false;
    char name[64];
    return xkb_keysym_get_name(symbol,name,sizeof(name)) > 0 && std::strncmp(name,"dead_",5) == 0;
}

using KeyValues = std::array<std::array<uint16_t,128>,32>;
#ifdef MINE_HAVE_XKB_COMPOSE_ITERATOR
using KeySymbols = std::array<std::array<xkb_keysym_t,128>,32>;
#endif

inline uint16_t textOutput(const std::vector<uint16_t> &value,std::vector<std::vector<uint16_t>> &sequences) {
    if (value.empty()) return 0xffff;
    if (value.size()==1 && (value[0]&0xc000)!=0x4000 && (value[0]&0xc000)!=0x8000) return value[0];
    auto existing=std::find(sequences.begin(),sequences.end(),value);
    size_t index=existing-sequences.begin();
    if (index>=0x4000) return 0xffff;
    if (existing==sequences.end()) sequences.push_back(value);
    return 0x8000|index;
}

#ifdef MINE_HAVE_XKB_COMPOSE_ITERATOR
struct ComposeTransition {
    uint16_t output=0xffff, next=0;
};
struct ComposeNode {
    std::map<xkb_keysym_t,ComposeTransition> transitions;
    uint16_t terminator=0xffff;
};

inline bool appendCompose(Layout &layout,UCKeyboardTypeHeader &header,KeyValues &tables,
                          const KeySymbols &symbols,const std::set<xkb_keysym_t> &firstKeys,
                          const std::set<xkb_keysym_t> &mapped,xkb_compose_table *compose,
                          std::vector<std::vector<uint16_t>> &sequences) {
    if (firstKeys.empty()) return true;
    if (!compose) return false;
    using Iterator = std::unique_ptr<xkb_compose_table_iterator,decltype(&xkb_compose_table_iterator_free)>;
    Iterator iterator(xkb_compose_table_iterator_new(compose),xkb_compose_table_iterator_free);
    if (!iterator) return false;
    std::vector<ComposeNode> nodes(1);
    while (auto *entry=xkb_compose_table_iterator_next(iterator.get())) {
        size_t count=0;
        const auto *path=xkb_compose_table_entry_sequence(entry,&count);
        if (count<2 || !firstKeys.contains(path[0])) continue;
        bool standalone=count==2 && (path[1]==XKB_KEY_space || path[1]==path[0]);
        if (!standalone && std::any_of(path+1,path+count,[&](auto symbol){return !mapped.contains(symbol);})) continue;
        const char *text=xkb_compose_table_entry_utf8(entry);
        std::vector<uint16_t> chars;
        if (!text || !*text || !utf16(text,std::strlen(text),chars) || chars.size()>255) continue;
        uint16_t output=textOutput(chars,sequences), node=0;
        for (size_t i=0;i+1<count;++i) {
            auto &transition=nodes[node].transitions[path[i]];
            if (!transition.next) {
                if (nodes.size()>=UINT16_MAX) return false;
                transition.next=static_cast<uint16_t>(nodes.size());
                node=transition.next;
                nodes.emplace_back();
            } else node=transition.next;
        }
        nodes[node].transitions[path[count-1]]={output,0};
        if (standalone && (path[1]==XKB_KEY_space || nodes[node].terminator==0xffff))
            nodes[node].terminator=output;
    }
    if (nodes.size()==1) return false;

    struct Record {
        uint16_t output, next;
        std::vector<UCKeyStateEntryRange> entries;
    };
    std::map<xkb_keysym_t,std::vector<UCKeyStateEntryRange>> bySymbol;
    for (uint32_t state=1;state<nodes.size();++state)
        for (const auto &[symbol,value]:nodes[state].transitions)
            bySymbol[symbol].push_back({static_cast<uint16_t>(state),0,0,value.output,value.next});
    std::map<std::pair<xkb_keysym_t,uint16_t>,uint16_t> indices;
    std::vector<Record> records;
    for (size_t table=0;table<tables.size();++table) {
        for (size_t key=0;key<tables[table].size();++key) {
            auto symbol=symbols[table][key];
            auto initial=nodes[0].transitions.find(symbol);
            uint16_t next=initial==nodes[0].transitions.end() ? 0 : initial->second.next;
            auto states=bySymbol.find(symbol);
            if (!next && states==bySymbol.end()) continue;
            uint16_t &value=tables[table][key];
            auto [item,inserted]=indices.try_emplace({symbol,value},static_cast<uint16_t>(records.size()));
            if (inserted) {
                if (records.size()>=0x4000) return false;
                records.push_back({value,next,states==bySymbol.end() ? std::vector<UCKeyStateEntryRange>() : states->second});
            }
            value=0x4000|item->second;
        }
    }
    while (layout.data.size()%4) layout.data.push_back(0);
    header.keyStateRecordsIndexOffset=layout.data.size();
    append(layout.data,uint16_t(kUCKeyStateRecordsIndexFormat));
    append(layout.data,uint16_t(records.size()));
    size_t offsets=layout.data.size();
    layout.data.resize(offsets+sizeof(uint32_t)*records.size());
    for (size_t i=0;i<records.size();++i) {
        const auto &record=records[i];
        store(layout.data,offsets+i*sizeof(uint32_t),uint32_t(layout.data.size()));
        append(layout.data,record.output);
        append(layout.data,record.next);
        append(layout.data,uint16_t(record.entries.size()));
        append(layout.data,uint16_t(record.entries.empty()?0:kUCKeyStateEntryRangeFormat));
        for (auto entry:record.entries) append(layout.data,entry);
    }
    header.keyStateTerminatorsOffset=layout.data.size();
    append(layout.data,uint16_t(kUCKeyStateTerminatorsFormat));
    append(layout.data,uint16_t(nodes.size()-1));
    for (size_t i=1;i<nodes.size();++i) append(layout.data,nodes[i].terminator);
    while (layout.data.size()%4) layout.data.push_back(0);
    return true;
}
#endif

template<class VirtualKey>Layout build(xkb_keymap *keymap,uint32_t group,VirtualKey virtualKey,xkb_compose_table *compose=nullptr){
 Layout result;if(!keymap||group>=xkb_keymap_num_layouts(keymap))return result;
 if(const char *name=xkb_keymap_layout_get_name(keymap,group))result.name=name;
 xkb_state *state=xkb_state_new(keymap);if(!state)return result;
 std::array<xkb_keycode_t,128> codes{};
 for(unsigned evdev=0;evdev<=0x2ff;evdev++){unsigned mac=virtualKey(evdev);if(mac<codes.size())codes[mac]=evdev+8;}
 KeyValues tables;for(auto &table:tables)table.fill(0xffff);
 std::set<xkb_keysym_t> firstKeys;
#ifdef MINE_HAVE_XKB_COMPOSE_ITERATOR
 KeySymbols keySymbols{};
 std::set<xkb_keysym_t> mapped;
#endif
 std::vector<std::vector<uint16_t>> sequences;std::array<bool,128> ascii{};bool supported=true;
 const char *names[]={XKB_MOD_NAME_LOGO,XKB_MOD_NAME_SHIFT,XKB_MOD_NAME_CAPS,XKB_MOD_NAME_ALT,XKB_MOD_NAME_CTRL};
 xkb_mod_mask_t bits[5]={};for(unsigned n=0;n<5;n++){auto index=xkb_keymap_mod_get_index(keymap,names[n]);if(index<32)bits[n]=xkb_mod_mask_t(1)<<index;}
 for(unsigned modifier=0;modifier<32;modifier++){
  xkb_mod_mask_t down=0,locked=0;for(unsigned n=0;n<5;n++)if(modifier&(1u<<n)){if(n==2)locked|=bits[n];else down|=bits[n];}
  xkb_state_update_mask(state,down,0,locked,0,0,group);
  for(unsigned key=0;key<codes.size();key++){
   if(!codes[key])continue;
   const xkb_keysym_t *symbols=nullptr;int count=xkb_state_key_get_syms(state,codes[key],&symbols);
   if(count==1) {
#ifdef MINE_HAVE_XKB_COMPOSE_ITERATOR
    keySymbols[modifier][key]=symbols[0];mapped.insert(symbols[0]);
#endif
    if(composeKey(symbols[0])) firstKeys.insert(symbols[0]);
   }
   char text[64];int bytes=xkb_state_key_get_utf8(state,codes[key],text,sizeof(text));if(bytes<=0)continue;
   if(bytes>=int(sizeof(text))){supported=false;continue;}
   std::vector<uint16_t> value;if(!utf16(text,bytes,value)||value.size()>255){supported=false;continue;}
   if(value.size()==1&&value[0]<128)ascii[value[0]]=true;
   tables[modifier][key]=textOutput(value,sequences);
  }
 }
 xkb_state_unref(state);
 if(!supported)return result;
 result.flags|=MINE_KEYBOARD_ASCII_KNOWN;
 if(std::all_of(ascii.begin()+32,ascii.begin()+127,[](bool x){return x;}))result.flags|=MINE_KEYBOARD_ASCII_CAPABLE;
 UCKeyboardLayout header{};header.keyLayoutHeaderFormat=kUCKeyLayoutHeaderFormat;header.keyLayoutDataVersion=0x100;header.keyboardTypeCount=1;
 header.keyboardTypeList[0].keyboardTypeLast=255;
 append(result.data,header);
#ifdef MINE_HAVE_XKB_COMPOSE_ITERATOR
 if(!appendCompose(result,header.keyboardTypeList[0],tables,keySymbols,firstKeys,mapped,compose,sequences))
  result.flags|=MINE_KEYBOARD_STATEFUL_UNSUPPORTED;
#else
 (void)compose;
 if(!firstKeys.empty())result.flags|=MINE_KEYBOARD_STATEFUL_UNSUPPORTED;
#endif
 header.keyboardTypeList[0].keyModifiersToTableNumOffset=result.data.size();
 append(result.data,uint16_t(kUCKeyModifiersToTableNumFormat));append(result.data,uint16_t(0));append(result.data,uint32_t(256));
 for(unsigned n=0;n<256;n++){unsigned bits=n&31;if(n&32)bits|=2;if(n&64)bits|=8;if(n&128)bits|=16;append(result.data,uint8_t(bits));}
 header.keyboardTypeList[0].keyToCharTableIndexOffset=result.data.size();
 append(result.data,uint16_t(kUCKeyToCharTableIndexFormat));append(result.data,uint16_t(128));append(result.data,uint32_t(32));
 auto offsets=result.data.size();for(unsigned n=0;n<32;n++)append(result.data,uint32_t(0));
 for(unsigned n=0;n<32;n++){store(result.data,offsets+4*n,uint32_t(result.data.size()));for(auto c:tables[n])append(result.data,c);}
 while(result.data.size()%4)result.data.push_back(0);
 if(!sequences.empty()){
  uint32_t start=result.data.size();header.keyboardTypeList[0].keySequenceDataIndexOffset=start;
  append(result.data,uint16_t(kUCKeySequenceDataIndexFormat));append(result.data,uint16_t(sequences.size()));
  uint32_t list=result.data.size();for(unsigned n=0;n<=sequences.size();n++)append(result.data,uint16_t(0));
  for(unsigned n=0;n<sequences.size();n++){
   if(result.data.size()-start>UINT16_MAX){result.data.clear();return result;}
   store(result.data,list+2*n,uint16_t(result.data.size()-start));for(auto c:sequences[n])append(result.data,c);
  }
  if(result.data.size()-start>UINT16_MAX){result.data.clear();return result;}
  store(result.data,list+2*sequences.size(),uint16_t(result.data.size()-start));
 }
 store(result.data,0,header);result.flags|=MINE_KEYBOARD_UNICODE_DATA;return result;
}
} // namespace mine::keyboard_layout
