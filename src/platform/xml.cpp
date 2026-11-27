// SPDX-License-Identifier: MIT
#include "xml.hpp"
#include <libxml/parser.h>
#include <libxml/HTMLparser.h>
#include <libxml/dict.h>
#include <libxml/tree.h>
#include <libxml/xmlsave.h>
#include <libxml/xpath.h>
#include <libxml/xpathInternals.h>
#include <algorithm>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <vector>
namespace mine {
void *guest_malloc(size_t size);
namespace xml_bridge {
void error(void *opaque,const xmlError *value) {
    auto *out=static_cast<mine_xml_error *>(opaque);
    if(!out || !value)return;
    out->code=value->code;out->line=value->line;out->column=value->int2;
    std::snprintf(out->message,sizeof(out->message),"%s",value->message ? value->message : "XML error");
}
void failure(mine_xml_error *out,const char *message) {
    if(out){*out={};out->code=1;std::snprintf(out->message,sizeof(out->message),"%s",message);}
}
uintptr_t parse(const void *bytes,size_t length,uint64_t options,mine_xml_error *out) {
    if(out)*out={};
    constexpr uint64_t supported=MINE_XML_INPUT_UTF8|(1ULL<<9)|(1ULL<<10)|(1ULL<<13)|(1ULL<<19)|
        (1ULL<<22)|(1ULL<<24)|(1ULL<<25)|(1ULL<<26);
    if(options&~supported){failure(out,"Unsupported XML options");return 0;}
    if(!bytes || length>INT_MAX){failure(out,"Invalid XML data");return 0;}
    if(options & (1ULL<<9)) {
        std::unique_ptr<htmlParserCtxt,decltype(&htmlFreeParserCtxt)> html(htmlNewParserCtxt(),htmlFreeParserCtxt);
        if(!html){failure(out,"Cannot allocate HTML parser");return 0;}
        xmlCtxtSetErrorHandler(html.get(),error,out);
        int flags=HTML_PARSE_RECOVER|HTML_PARSE_NONET|HTML_PARSE_NOERROR|HTML_PARSE_NOWARNING;
        auto *doc=htmlCtxtReadMemory(html.get(),static_cast<const char *>(bytes),length,nullptr,
            options&MINE_XML_INPUT_UTF8 ? "UTF-8" : nullptr,flags);
        if(!doc && out && !out->code)failure(out,"Cannot parse HTML document");
        return reinterpret_cast<uintptr_t>(doc);
    }
    std::unique_ptr<xmlParserCtxt,decltype(&xmlFreeParserCtxt)> ctxt(xmlNewParserCtxt(),xmlFreeParserCtxt);
    if(!ctxt){failure(out,"Cannot allocate XML parser");return 0;}
    xmlCtxtSetErrorHandler(ctxt.get(),error,out);
    // Sparkle passes NSXMLNodeLoadExternalEntitiesNever. Do not invoke a second
    // file/network loader behind Mine's existing URL loading stack.
    int flags=XML_PARSE_NONET|XML_PARSE_NO_XXE;
    if(!(options&(1ULL<<25)))flags|=XML_PARSE_NOBLANKS;
    if(!(options&(1ULL<<24)))flags|=XML_PARSE_NOCDATA;
    if(options&(1ULL<<10))flags|=XML_PARSE_RECOVER;
    xmlDoc *doc=xmlCtxtReadMemory(ctxt.get(),static_cast<const char *>(bytes),length,nullptr,options&MINE_XML_INPUT_UTF8 ? "UTF-8" : nullptr,flags);
    if(doc && (options&(1ULL<<13)) && xmlCtxtValidateDocument(ctxt.get(),doc)!=1) {
        xmlFreeDoc(doc);doc=nullptr;
    }
    if(!doc && out && !out->code)failure(out,"Cannot parse XML document");
    return reinterpret_cast<uintptr_t>(doc);
}
void destroy(uintptr_t doc) { xmlFreeDoc(reinterpret_cast<xmlDoc *>(doc)); }
uintptr_t root(uintptr_t doc) { return reinterpret_cast<uintptr_t>(xmlDocGetRootElement(reinterpret_cast<xmlDoc *>(doc))); }
uintptr_t create_document(uintptr_t pointer) {
    auto *source=reinterpret_cast<xmlNode *>(pointer);
    if(source && source->type!=XML_ELEMENT_NODE)return 0;
    std::unique_ptr<xmlDoc,decltype(&xmlFreeDoc)> doc(xmlNewDoc(BAD_CAST "1.0"),xmlFreeDoc);
    if(!doc)return 0;
    if(source) {
        xmlNode *copy=xmlDocCopyNode(source,doc.get(),1);
        if(!copy)return 0;
        xmlDocSetRootElement(doc.get(),copy);
    }
    return reinterpret_cast<uintptr_t>(doc.release());
}
uintptr_t dtd(uintptr_t document) {
    auto *doc=reinterpret_cast<xmlDoc *>(document);
    return reinterpret_cast<uintptr_t>(doc ? xmlGetIntSubset(doc) : nullptr);
}
uintptr_t create_dtd(const void *bytes,size_t length,uint64_t options,mine_xml_error *out) {
    if(out)*out={};
    constexpr uint64_t supported=(1ULL<<19)|(1ULL<<22)|(1ULL<<25);
    if((!bytes && length) || length>INT_MAX || (options&~supported)) {failure(out,"Invalid DTD input");return 0;}
    if(!bytes) return reinterpret_cast<uintptr_t>(xmlNewDtd(nullptr,nullptr,nullptr,nullptr));
    std::unique_ptr<xmlParserCtxt,decltype(&xmlFreeParserCtxt)> parser(xmlNewParserCtxt(),xmlFreeParserCtxt);
    if(!parser){failure(out,"Cannot allocate DTD parser");return 0;}
    xmlCtxtSetErrorHandler(parser.get(),error,out);
    xmlCtxtSetOptions(parser.get(),XML_PARSE_NONET|XML_PARSE_NO_XXE);
    xmlParserInput *input=xmlNewInputFromMemory(nullptr,bytes,length,static_cast<xmlParserInputFlags>(0));
    if(!input){failure(out,"Cannot allocate DTD input");return 0;}
    xmlDtd *result=xmlCtxtParseDtd(parser.get(),input,nullptr,nullptr);
    if(!result){if(out&&!out->code)failure(out,"Cannot parse DTD");return 0;}
    // The parser uses placeholder identifiers when none were supplied.
    xmlFree(result->ExternalID);result->ExternalID=nullptr;
    xmlFree(result->SystemID);result->SystemID=nullptr;
    xmlFree(const_cast<xmlChar *>(result->name));result->name=nullptr;
    return reinterpret_cast<uintptr_t>(result);
}
void destroy_dtd(uintptr_t dtd) { xmlFreeDtd(reinterpret_cast<xmlDtd *>(dtd)); }
int set_dtd(uintptr_t document,uintptr_t declaration,uintptr_t *detached) {
    auto *doc=reinterpret_cast<xmlDoc *>(document);
    auto *source=reinterpret_cast<xmlDtd *>(declaration);
    if(!doc || !detached || (source && source->type!=XML_DTD_NODE))return -1;
    *detached=0;
    xmlDtd *old=xmlGetIntSubset(doc);
    if(old==source)return 0;
    xmlDtd *next=source ? xmlCopyDtd(source) : nullptr;
    if(source && !next)return -1;
    xmlNode *rootNode=xmlDocGetRootElement(doc);
    if(next && !next->name)next->name=xmlStrdup(rootNode ? rootNode->name : BAD_CAST "root");
    if(next && !next->name){xmlFreeDtd(next);return -1;}
    if(next) {
        auto *node=reinterpret_cast<xmlNode *>(next);
        auto *previous=old ? reinterpret_cast<xmlNode *>(old) : rootNode;
        xmlNode *inserted=previous ? xmlAddPrevSibling(previous,node) : xmlAddChild(reinterpret_cast<xmlNode *>(doc),node);
        if(!inserted){xmlFreeDtd(next);return -1;}
    }
    if(old)xmlUnlinkNode(reinterpret_cast<xmlNode *>(old));
    doc->intSubset=next;
    *detached=reinterpret_cast<uintptr_t>(old);
    return 0;
}
int set_text(uintptr_t pointer,int32_t field,const char *value) {
    auto *node=reinterpret_cast<xmlNode *>(pointer);
    if(!node)return -1;
    const xmlChar *name=BAD_CAST value;
    const xmlChar **slot=nullptr;
    xmlChar **identifier=nullptr;
    if(node->type==XML_DTD_NODE) {
        auto *declaration=reinterpret_cast<xmlDtd *>(node);
        if(field==MINE_XML_NAME) {
            if(name && xmlValidateName(name,0))return -1;
            slot=&declaration->name;
        } else if(field==MINE_XML_PUBLIC_ID)identifier=&declaration->ExternalID;
        else if(field==MINE_XML_SYSTEM_ID)identifier=&declaration->SystemID;
    } else if(node->type==XML_DOCUMENT_NODE || node->type==XML_HTML_DOCUMENT_NODE) {
        auto *doc=reinterpret_cast<xmlDoc *>(node);
        if(field==MINE_XML_VERSION)identifier=&doc->version;
        else if(field==MINE_XML_ENCODING)identifier=&doc->encoding;
    }
    if(!slot && !identifier)return -1;
    xmlChar *copy=name ? xmlStrdup(name) : nullptr;
    if(name && !copy)return -1;
    const xmlChar *old=slot ? *slot : *identifier;
    if(old && (!node->doc || !node->doc->dict || !xmlDictOwns(node->doc->dict,old)))
        xmlFree(const_cast<xmlChar *>(old));
    if(slot)*slot=copy;
    else *identifier=copy;
    return 0;
}
int validate(uintptr_t pointer,mine_xml_error *out) {
    if(out)*out={};
    auto *doc=reinterpret_cast<xmlDoc *>(pointer);
    std::unique_ptr<xmlParserCtxt,decltype(&xmlFreeParserCtxt)> parser(xmlNewParserCtxt(),xmlFreeParserCtxt);
    if(!doc || !parser){failure(out,"Cannot validate XML document");return 0;}
    xmlCtxtSetErrorHandler(parser.get(),error,out);
    xmlCtxtSetOptions(parser.get(),XML_PARSE_NONET|XML_PARSE_NO_XXE);
    if(xmlCtxtValidateDocument(parser.get(),doc)==1)return 1;
    if(out && !out->code)failure(out,"XML document does not match its DTD");
    return 0;
}
bool save(xmlNode *node,int32_t options,const char *encoding,xmlBuffer *bytes) {
    if(!node || !bytes)return false;
    int flags=options&(1<<17) ? XML_SAVE_FORMAT : 0;
    if((options&(1<<1)) && !(options&(1<<2)))flags|=XML_SAVE_NO_EMPTY;
    xmlSaveCtxt *writer=xmlSaveToBuffer(bytes,encoding,flags);
    if(!writer)return false;
    long result;
    if(node->type==XML_DOCUMENT_NODE || node->type==XML_HTML_DOCUMENT_NODE) {
        auto *doc=reinterpret_cast<xmlDoc *>(node);
        result=xmlSaveDoc(writer,doc);
    } else result=xmlSaveTree(writer,node);
    return xmlSaveClose(writer)>=0 && result>=0;
}
size_t serialize(uintptr_t pointer,int32_t options,char *buffer,size_t capacity) {
    auto *node=reinterpret_cast<xmlNode *>(pointer);
    std::unique_ptr<xmlBuffer,decltype(&xmlBufferFree)> bytes(xmlBufferCreate(),xmlBufferFree);
    if(!save(node,options,"UTF-8",bytes.get()))return 0;
    size_t length=xmlBufferLength(bytes.get());
    if(buffer && capacity) {
        size_t count=std::min(length,capacity-1);
        std::memcpy(buffer,xmlBufferContent(bytes.get()),count);buffer[count]=0;
    }
    return length;
}
int serialize_data(uintptr_t pointer,int32_t options,void **output,size_t *length) {
    if(!output || !length)return -1;
    *output=nullptr;*length=0;
    auto *doc=reinterpret_cast<xmlDoc *>(pointer);
    if(!doc || (doc->type!=XML_DOCUMENT_NODE && doc->type!=XML_HTML_DOCUMENT_NODE))return -1;
    std::unique_ptr<xmlBuffer,decltype(&xmlBufferFree)> bytes(xmlBufferCreate(),xmlBufferFree);
    const char *encoding=doc->encoding ? reinterpret_cast<const char *>(doc->encoding) : "UTF-8";
    if(!save(reinterpret_cast<xmlNode *>(doc),options,encoding,bytes.get()))return -1;
    size_t count=xmlBufferLength(bytes.get());
    if(count) {
        void *copy=guest_malloc(count);
        if(!copy)return -1;
        std::memcpy(copy,xmlBufferContent(bytes.get()),count);*output=copy;
    }
    *length=count;return 0;
}
void info(uintptr_t pointer,struct mine_xml_info *out) {
    *out={};auto *node=reinterpret_cast<xmlNode *>(pointer);if(!node)return;
    switch(node->type){
    case XML_DOCUMENT_NODE:case XML_HTML_DOCUMENT_NODE:out->kind=1;break;
    case XML_ELEMENT_NODE:out->kind=2;break;
    case XML_ATTRIBUTE_NODE:out->kind=3;break;
    case XML_PI_NODE:out->kind=5;break;
    case XML_COMMENT_NODE:out->kind=6;break;
    case XML_TEXT_NODE:case XML_CDATA_SECTION_NODE:case XML_ENTITY_REF_NODE:out->kind=7;break;
    case XML_DTD_NODE:out->kind=8;break;
    case XML_ENTITY_DECL:out->kind=9;break;
    case XML_ATTRIBUTE_DECL:out->kind=10;break;
    case XML_ELEMENT_DECL:out->kind=11;break;
    default:break;
    }
    out->line=xmlGetLineNo(node);out->parent=reinterpret_cast<uintptr_t>(node->parent);
    out->next=reinterpret_cast<uintptr_t>(node->next);out->previous=reinterpret_cast<uintptr_t>(node->prev);
}
std::string qualified(xmlNode *node) {
    std::string value;
    if(node->type!=XML_ELEMENT_NODE && node->type!=XML_ATTRIBUTE_NODE && node->type!=XML_PI_NODE &&
        node->type!=XML_DTD_NODE && node->type!=XML_ENTITY_DECL && node->type!=XML_ATTRIBUTE_DECL &&
        node->type!=XML_ELEMENT_DECL)return value;
    if((node->type==XML_ELEMENT_NODE || node->type==XML_ATTRIBUTE_NODE) && node->ns && node->ns->prefix){value=reinterpret_cast<const char *>(node->ns->prefix);value+=':';}
    if(node->name)value+=reinterpret_cast<const char *>(node->name);
    return value;
}
size_t text(uintptr_t pointer,int32_t field,char *buffer,size_t capacity) {
    auto *node=reinterpret_cast<xmlNode *>(pointer);std::string value;
    if(!node)return 0;
    try {
        switch(field){
        case MINE_XML_NAME:if(node->type!=XML_DOCUMENT_NODE)value=qualified(node);break;
        case MINE_XML_LOCAL_NAME:if((node->type==XML_ELEMENT_NODE || node->type==XML_ATTRIBUTE_NODE || node->type==XML_PI_NODE || node->type==XML_DTD_NODE) && node->name)value=reinterpret_cast<const char *>(node->name);break;
        case MINE_XML_URI:case MINE_XML_PREFIX:
            if((node->type==XML_ELEMENT_NODE || node->type==XML_ATTRIBUTE_NODE) && node->ns){
                const xmlChar *p=field==MINE_XML_URI ? node->ns->href : node->ns->prefix;
                if(p)value=reinterpret_cast<const char *>(p);
            }break;
        case MINE_XML_VALUE:{
            xmlChar *p=xmlNodeGetContent(node);if(p){value=reinterpret_cast<const char *>(p);xmlFree(p);}break;
        }
        case MINE_XML_MARKUP:{
            xmlBuffer *b=xmlBufferCreate();if(!b)break;
            xmlNodeDump(b,node->doc,node,0,0);
            if(xmlBufferContent(b))value=reinterpret_cast<const char *>(xmlBufferContent(b));
            xmlBufferFree(b);break;
        }
        case MINE_XML_VERSION:case MINE_XML_ENCODING:
            if(node->type==XML_DOCUMENT_NODE || node->type==XML_HTML_DOCUMENT_NODE) {
                auto *doc=reinterpret_cast<xmlDoc *>(node);
                const xmlChar *part=field==MINE_XML_VERSION ? doc->version : doc->encoding;
                if(part)value=reinterpret_cast<const char *>(part);
            }break;
        case MINE_XML_PUBLIC_ID:case MINE_XML_SYSTEM_ID:
            if(node->type==XML_DTD_NODE) {
                auto *dtd=reinterpret_cast<xmlDtd *>(node);
                const xmlChar *part=field==MINE_XML_PUBLIC_ID ? dtd->ExternalID : dtd->SystemID;
                if(part)value=reinterpret_cast<const char *>(part);
            }break;
        }
        if(buffer && capacity){size_t n=std::min(capacity-1,value.size());std::memcpy(buffer,value.data(),n);buffer[n]=0;}
        return value.size();
    }catch(...){return 0;}
}
intptr_t nodes(uintptr_t document,uintptr_t pointer,int32_t query,const char *value,uintptr_t *buffer,size_t capacity,mine_xml_error *out) {
    if(out)*out={};
    auto *doc=reinterpret_cast<xmlDoc *>(document);auto *node=reinterpret_cast<xmlNode *>(pointer);
    if(!node || (!doc && query==MINE_XML_XPATH)){failure(out,"Missing XML document or node");return -1;}
    try {
        std::vector<uintptr_t> values;
        auto add=[&](xmlNode *n){values.push_back(reinterpret_cast<uintptr_t>(n));};
        if(query==MINE_XML_XPATH){
            std::unique_ptr<xmlXPathContext,decltype(&xmlXPathFreeContext)> context(xmlXPathNewContext(doc),xmlXPathFreeContext);
            if(!context){failure(out,"Cannot allocate XPath context");return -1;}
            context->node=node;xmlXPathSetErrorHandler(context.get(),error,out);
            xmlNode *scope=node->type==XML_DOCUMENT_NODE ? xmlDocGetRootElement(doc) : node;
            if(scope && scope->type!=XML_ELEMENT_NODE)scope=scope->parent;
            xmlNs **names=scope ? xmlGetNsList(doc,scope) : nullptr;
            if(names){for(size_t i=0;names[i];++i)if(names[i]->prefix)xmlXPathRegisterNs(context.get(),names[i]->prefix,names[i]->href);xmlFree(names);}
            std::unique_ptr<xmlXPathObject,decltype(&xmlXPathFreeObject)> result(xmlXPathEvalExpression(BAD_CAST value,context.get()),xmlXPathFreeObject);
            if(!result){if(out && !out->code)failure(out,"Invalid XPath expression");return -1;}
            if(result->type!=XPATH_NODESET){failure(out,"Only XPath node-set results are supported");return -1;}
            if(result->nodesetval)for(int i=0;i<result->nodesetval->nodeNr;++i){
                xmlNode *n=result->nodesetval->nodeTab[i];
                if(n->type==XML_NAMESPACE_DECL){failure(out,"XPath namespace nodes are not supported");return -1;}
                add(n);
            }
        }else if(query==MINE_XML_ATTRIBUTES){
            if(node->type==XML_ELEMENT_NODE)for(xmlAttr *a=node->properties;a;a=a->next)add(reinterpret_cast<xmlNode *>(a));
        }else for(xmlNode *child=node->children;child;child=child->next){
            if(query==MINE_XML_CHILDREN || (query==MINE_XML_ELEMENTS && child->type==XML_ELEMENT_NODE && qualified(child)==value))add(child);
        }
        if(buffer)std::copy_n(values.begin(),std::min(capacity,values.size()),buffer);
        return values.size();
    }catch(...){failure(out,"Cannot allocate XML query result");return -1;}
}
} // namespace xml_bridge
uintptr_t xml_symbol(const std::string &symbol) {
#define BRIDGE(name) if(symbol=="_mine_host_xml_" #name)return reinterpret_cast<uintptr_t>(&xml_bridge::name)
    BRIDGE(parse);BRIDGE(destroy);BRIDGE(root);BRIDGE(info);BRIDGE(text);BRIDGE(nodes);
    BRIDGE(create_document);BRIDGE(dtd);BRIDGE(create_dtd);BRIDGE(set_dtd);BRIDGE(destroy_dtd);
    BRIDGE(set_text);BRIDGE(validate);BRIDGE(serialize);BRIDGE(serialize_data);
#undef BRIDGE
    return 0;
}
} // namespace mine
