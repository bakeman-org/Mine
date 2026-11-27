// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/spelling.h"
#include <enchant.h>
#include <algorithm>
#include <cerrno>
#include <climits>
#include <cstring>
#include <map>
#include <mutex>
#include <new>
#include <string>
#include <vector>
namespace mine {
namespace {
struct Dictionaries {
    std::mutex lock;
    EnchantBroker *broker=enchant_broker_init();
    std::map<std::string,EnchantDict *> byLanguage;
    ~Dictionaries(){if(broker){for(auto &entry:byLanguage)enchant_broker_free_dict(broker,entry.second);enchant_broker_free(broker);}}
    EnchantDict *get(const char *language){
        auto found=byLanguage.find(language);if(found!=byLanguage.end())return found->second;
        auto *dictionary=enchant_broker_request_dict(broker,language);
        if(dictionary)byLanguage.emplace(language,dictionary);return dictionary;
    }
};
static void language(const char *tag,const char *,const char *,const char *,void *data) {
    static_cast<std::vector<std::string> *>(data)->emplace_back(tag);
}
int request(unsigned op,const char *locale,const char *word,char *out,uint32_t capacity) {
    try {
        static Dictionaries state;
        std::lock_guard lock(state.lock);if(!state.broker)return -ENODEV;
        std::vector<std::string> entries;
        if(op==MINE_SPELL_LANGUAGES){
            enchant_broker_list_dicts(state.broker,language,&entries);std::sort(entries.begin(),entries.end());
            entries.erase(std::unique(entries.begin(),entries.end()),entries.end());
        } else {
            if(!locale || !*locale)return -EINVAL;
            auto *dict=state.get(locale);
            if(op==MINE_SPELL_HAS_DICTIONARY)return dict!=nullptr;
            if(!dict)return -ENOENT;
            if(!word || !*word || strlen(word)>16384)return -EINVAL;
            if(op==MINE_SPELL_CHECK)return enchant_dict_check(dict,word,-1);
            if(op!=MINE_SPELL_SUGGEST)return -EINVAL;
            size_t count=0;char **words=enchant_dict_suggest(dict,word,-1,&count);
            if(words){
                struct Drop { EnchantDict *d;char **words;~Drop(){enchant_dict_free_string_list(d,words);} } drop{dict,words};
                for(size_t i=0;i<count;i++)entries.emplace_back(words[i]);
            }
        }
        size_t size=1;for(const auto &entry:entries){if(entry.size()>=INT_MAX-size)return -ENOMEM;size+=entry.size()+1;}
        if(out&&capacity>=size){for(const auto &entry:entries){memcpy(out,entry.c_str(),entry.size()+1);out+=entry.size()+1;}*out=0;}
        return static_cast<int>(size);
    } catch(const std::bad_alloc &){return -ENOMEM;}
}
}
uintptr_t spelling_symbol(const std::string &name){return name=="_mine_host_spelling"?reinterpret_cast<uintptr_t>(&request):0;}
}
