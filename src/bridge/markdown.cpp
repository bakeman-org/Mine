// SPDX-License-Identifier: MIT -- CommonMark AST to attributed text and semantic runs.
#include "markdown.hpp"
#include <algorithm>
#include <climits>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <stdexcept>
#include <utility>
#include <vector>
#ifndef MINE_HAVE_CMARK
#define MINE_HAVE_CMARK 0
#endif
#if MINE_HAVE_CMARK
#include <cmark-gfm.h>
#include <cmark-gfm-core-extensions.h>
#endif
namespace mine {
namespace {
#if MINE_HAVE_CMARK
std::string quote(const std::string &value) {
    std::string out="\"";
    const char hex[]="0123456789abcdef";
    for (unsigned char byte:value) {
        if (byte=='"' || byte=='\\') {out+='\\';out+=char(byte);}
        else if (byte<32) {out+="\\u00";out+=hex[byte>>4];out+=hex[byte&15];}
        else out+=char(byte);
    }
    return out+'"';
}
struct Block {
    std::string kind, hint, alignments;
    int identity=0, argument=0;
};
struct Style {
    unsigned intent=0;
    std::string link,image;
    std::vector<Block> blocks;
};
struct Run {
    size_t start=0,length=0;
    Style style;
    int line=0,column=0,endLine=0,endColumn=0;
    bool syntheticSeparator=false;
};
struct Parsed {
    std::string text, guard;
    std::vector<Run> runs;
    std::vector<size_t> lineLengths;
    bool inlineOnly=false,preserve=false,partial=false;
    int identity=0;
    std::string clean(std::string value) const {
        if (guard.empty()) return value;
        for (const auto &marker:{guard+" "," "+guard}) {
            size_t at=0;
            while ((at=value.find(marker,at))!=std::string::npos) value.erase(at,marker.size());
        }
        return value;
    }
    void append(std::string value,const Style &style,cmark_node *node) {
        value=clean(std::move(value));
        if(inlineOnly && !preserve && !(style.intent&4)) {
            std::string compact;
            bool previous=!text.empty() && (text.back()==' ' || text.back()=='\n' || text.back()=='\t');
            for(char c:value) {
                bool whitespace=c==' ' || c=='\t' || c=='\r' || c=='\n' || c=='\f';
                if(whitespace) { if(!previous)compact+=' '; }
                else compact+=c;
                previous=whitespace;
            }
            value=std::move(compact);
        }
        if(value.empty()) return;
        Run run;run.start=text.size();run.length=value.size();run.style=style;
        if (node) {
            run.line=cmark_node_get_start_line(node);run.column=cmark_node_get_start_column(node);
            run.endLine=cmark_node_get_end_line(node);run.endColumn=cmark_node_get_end_column(node);
            if (inlineOnly) {
                auto adjust=[&](int line,int column) {
                    if(line<1 || size_t(line)>lineLengths.size())return 0;
                    return std::max(1,std::min(int(lineLengths[line-1]),column-int(guard.size())-1));
                };
                run.column=adjust(run.line,run.column);run.endColumn=adjust(run.endLine,run.endColumn);
            }
        }
        text+=value;runs.push_back(std::move(run));
    }
    void separator(const Style &style,cmark_node *node) {
        if(!text.empty() && text.back()!='\n') {
            size_t before=runs.size();
            append(inlineOnly && !preserve?" ":"\n",style,node);
            if(runs.size()!=before)runs.back().syntheticSeparator=true;
        }
    }
    void walk(cmark_node *node,Style style) {
        auto kind=cmark_node_get_type(node);
        const char *type=cmark_node_get_type_string(node);
        bool separatorAfter=kind==CMARK_NODE_PARAGRAPH || kind==CMARK_NODE_HEADING || kind==CMARK_NODE_CODE_BLOCK;
        Block descriptor;
        if(!inlineOnly) {
            switch(kind) {
            case CMARK_NODE_PARAGRAPH: descriptor.kind="paragraph";separatorAfter=true;break;
            case CMARK_NODE_HEADING: descriptor.kind="header";descriptor.argument=cmark_node_get_heading_level(node);separatorAfter=true;break;
            case CMARK_NODE_BLOCK_QUOTE: descriptor.kind="blockQuote";break;
            case CMARK_NODE_LIST: descriptor.kind=cmark_node_get_list_type(node)==CMARK_ORDERED_LIST?"orderedList":"unorderedList";break;
            case CMARK_NODE_ITEM: {
                descriptor.kind="listItem";auto *parent=cmark_node_parent(node);
                int ordinal=cmark_node_get_list_type(parent)==CMARK_ORDERED_LIST?cmark_node_get_list_start(parent):1;
                for(auto *previous=cmark_node_previous(node);previous;previous=cmark_node_previous(previous))++ordinal;
                descriptor.argument=std::max(ordinal,1);break;
            }
            case CMARK_NODE_CODE_BLOCK: descriptor.kind="codeBlock";if(auto *hint=cmark_node_get_fence_info(node))descriptor.hint=hint;separatorAfter=true;break;
            case CMARK_NODE_THEMATIC_BREAK:descriptor.kind="thematicBreak";separatorAfter=true;break;
            default:break;
            }
            if(std::strcmp(type,"table")==0) {
                descriptor.kind="table";
                unsigned count=cmark_gfm_extensions_get_table_columns(node);
                auto *alignment=cmark_gfm_extensions_get_table_alignments(node);
                for(unsigned i=0;i<count;++i)descriptor.alignments+=alignment?char(alignment[i]):'l';
            } else if(std::strcmp(type,"table_row")==0 || std::strcmp(type,"table_header")==0) {
                bool header=cmark_gfm_extensions_get_table_row_is_header(node);
                descriptor.kind=header?"tableHeaderRow":"tableRow";
                for(auto *previous=cmark_node_previous(node);previous;previous=cmark_node_previous(previous))++descriptor.argument;
                separatorAfter=true;
            } else if(std::strcmp(type,"table_cell")==0) {
                descriptor.kind="tableCell";
                for(auto *previous=cmark_node_previous(node);previous;previous=cmark_node_previous(previous))++descriptor.argument;
                if(cmark_node_previous(node))append("\t",style,node);
            }
            if(!descriptor.kind.empty()) {
                descriptor.identity=++identity;
                style.blocks.push_back(descriptor);
            }
        }
        switch(kind) {
        case CMARK_NODE_TEXT: if(auto *literal=cmark_node_get_literal(node))append(literal,style,node);return;
        case CMARK_NODE_CODE: style.intent|=4;if(auto *literal=cmark_node_get_literal(node))append(literal,style,node);return;
        case CMARK_NODE_CODE_BLOCK:if(auto *literal=cmark_node_get_literal(node))append(literal,style,node);break;
        case CMARK_NODE_THEMATIC_BREAK:append("\n",style,node);break;
        case CMARK_NODE_HTML_INLINE:style.intent|=256;if(auto *literal=cmark_node_get_literal(node))append(literal,style,node);return;
        case CMARK_NODE_HTML_BLOCK:style.intent|=512;if(auto *literal=cmark_node_get_literal(node))append(literal,style,node);break;
        case CMARK_NODE_SOFTBREAK:style.intent|=64;append(preserve?"\n":" ",style,node);return;
        case CMARK_NODE_LINEBREAK:style.intent|=128;append("\n",style,node);return;
        case CMARK_NODE_EMPH:style.intent|=1;break;
        case CMARK_NODE_STRONG:style.intent|=2;break;
        case CMARK_NODE_LINK:if(auto *url=cmark_node_get_url(node))style.link=url;break;
        case CMARK_NODE_IMAGE:if(auto *url=cmark_node_get_url(node))style.image=url;break;
        default:break;
        }
        if(std::strcmp(type,"strikethrough")==0)style.intent|=32;
        for(auto *child=cmark_node_first_child(node);child;child=cmark_node_next(child))walk(child,style);
        if(separatorAfter && !preserve)separator(style,node);
    }
    std::string json() {
        // Paragraph separators are semantic boundaries between blocks, not a
        // trailing newline added to every caller's document.
        if(!preserve && !runs.empty() && runs.back().syntheticSeparator) {
            text.pop_back();
            if(!runs.empty() && runs.back().start==text.size() && runs.back().length==1)runs.pop_back();
            else if(!runs.empty())--runs.back().length;
        }
        std::string out="{\"text\":"+quote(text)+",\"partial\":"+(partial?"true":"false")+",\"runs\":[";
        bool first=true;
        for(const auto &run:runs) {
            if(!first)out+=',';
            first=false;
            out+="{\"start\":"+std::to_string(run.start)+",\"length\":"+std::to_string(run.length)+",\"intent\":"+std::to_string(run.style.intent);
            out+=",\"link\":"+quote(run.style.link)+",\"image\":"+quote(run.style.image);
            out+=",\"source\":["+std::to_string(run.line)+','+std::to_string(run.column)+','+std::to_string(run.endLine)+','+std::to_string(run.endColumn)+"],\"blocks\":[";
            bool firstBlock=true;
            for(const auto &item:run.style.blocks) {
                if(!firstBlock)out+=',';
                firstBlock=false;
                out+="{\"kind\":"+quote(item.kind)+",\"identity\":"+std::to_string(item.identity)+",\"argument\":"+std::to_string(item.argument)+",\"hint\":"+quote(item.hint)+",\"alignments\":"+quote(item.alignments)+'}';
            }
            out+="]}";
        }
        return out+"]}";
    }
};
using Document = std::unique_ptr<cmark_node,decltype(&cmark_node_free)>;
Document documentFor(const std::string &input) {
    static std::once_flag extensions;
    std::call_once(extensions,[]{cmark_gfm_core_extensions_ensure_registered();});
    std::unique_ptr<cmark_parser,decltype(&cmark_parser_free)> parser(cmark_parser_new(CMARK_OPT_VALIDATE_UTF8),cmark_parser_free);
    if(!parser)throw std::bad_alloc();
    for(const char *name:{"strikethrough", "table"})
        if(auto *extension=cmark_find_syntax_extension(name))cmark_parser_attach_syntax_extension(parser.get(),extension);
    cmark_parser_feed(parser.get(),input.data(),input.size());
    Document document(cmark_parser_finish(parser.get()),cmark_node_free);
    if(!document)throw std::bad_alloc();
    return document;
}
bool hasBlockMarkup(cmark_node *node) {
    auto kind=cmark_node_get_type(node);
    if((kind&CMARK_NODE_TYPE_MASK)==CMARK_NODE_TYPE_BLOCK && kind!=CMARK_NODE_DOCUMENT && kind!=CMARK_NODE_PARAGRAPH)return true;
    for(auto *child=cmark_node_first_child(node);child;child=cmark_node_next(child))if(hasBlockMarkup(child))return true;
    return false;
}
std::string parse(std::string input,uint32_t options) {
    Parsed result;result.inlineOnly=options&1;result.preserve=options&2;
    if(options&4) {
        size_t at=0;
        while((at=input.find("^[",at))!=std::string::npos) {
            if(at && input[at-1]=='\\'){at+=2;continue;}
            auto end=input.find("](",at+2);
            if(end==std::string::npos){at+=2;continue;}
            if(!(options&8))throw std::domain_error("Extended Markdown attributes are unsupported");
            input.resize(at);result.partial=true;break;
        }
    }
    if(result.preserve) {
        auto original=documentFor(input);
        if(hasBlockMarkup(original.get()))throw std::domain_error("Whitespace preserving block Markdown is unsupported");
        result.guard="\xef\xb7\x90";
        while(input.find(result.guard)!=std::string::npos)result.guard+="\xef\xb7\x90";
        std::string guarded;
        size_t start=0;
        do {
            size_t end=input.find('\n',start);if(end==std::string::npos)end=input.size();
            result.lineLengths.push_back(end-start);
            guarded+=result.guard+' '+input.substr(start,end-start)+' '+result.guard;
            if(end==input.size())break;
            guarded+='\n';start=end+1;
        } while(true);
        input=std::move(guarded);
    }
    auto document=documentFor(input);
    result.walk(document.get(),{});return result.json();
}
#endif
}
long guest_markdown_parse(const char *input,size_t length,uint32_t options,char *output,size_t capacity) {
    if((length&&!input) || length>LONG_MAX || options&~15u)return -22;
#if MINE_HAVE_CMARK
    try {
        // Query/copy pairs on the same thread reuse the actual parse result.
        struct Cache {std::string input,output;uint32_t options=UINT32_MAX;};
        static thread_local Cache cache;
        std::string source(input?input:"",length);
        if(cache.options!=options || cache.input!=source) {
            auto converted=parse(source,options);
            cache.input=std::move(source);cache.output=std::move(converted);cache.options=options;
        }
        if(cache.output.size()>LONG_MAX)return -12;
        if(output && capacity>=cache.output.size())std::memcpy(output,cache.output.data(),cache.output.size());
        return long(cache.output.size());
    } catch(const std::domain_error &) {return -45;}
      catch(const std::bad_alloc &) {return -12;}
      catch(const std::length_error &) {return -12;}
#else
    (void)output;(void)capacity;return -45;
#endif
}
uintptr_t markdown_symbol(const std::string &symbol) {
    return symbol=="_mine_host_markdown_parse"?reinterpret_cast<uintptr_t>(&guest_markdown_parse):0;
}
}
