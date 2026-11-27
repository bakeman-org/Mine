// SPDX-License-Identifier: MIT
#include "rect_lowering.hpp"
#include <algorithm>
#include <cctype>
#include <map>
#include <set>
namespace mine { namespace {
struct Token {std::string value;size_t begin,end;};
struct Edit {size_t begin,end;std::string value;};
bool identifier(char c){return std::isalnum((unsigned char)c)||c=='_';}
}
RectLowering lower_rectangle_shader(const std::string &source,RectFilter filter){
 RectLowering out;out.source=source;std::vector<Token> tokens;bool conditional=false;int version=110;
 auto reject=[&](const std::string &why){out.supported=false;out.changed=false;out.samplers.clear();out.source=source;out.reason=why;return out;};
 for(size_t n=0;n<source.size();){
  unsigned char c=source[n];if(std::isspace(c)){n++;continue;}
  if(c=='/'&&n+1<source.size()&&source[n+1]=='/'){n=source.find('\n',n);if(n==std::string::npos)break;continue;}
  if(c=='/'&&n+1<source.size()&&source[n+1]=='*'){auto end=source.find("*/",n+2);if(end==std::string::npos)return reject("unterminated comment");n=end+2;continue;}
  if(c=='#'){
   size_t end=source.find('\n',n);if(end==std::string::npos)end=source.size();auto line=source.substr(n,end-n);auto pos=line.find_first_not_of(" \t",1);if(pos==std::string::npos)return reject("empty directive");
   if(line.compare(pos,7,"version")==0){auto digit=line.find_first_of("0123456789",pos+7);if(digit==std::string::npos)return reject("invalid version");try{version=std::stoi(line.substr(digit));}catch(...){return reject("invalid version");}}
   else if(line.compare(pos,9,"extension")!=0)conditional=true;
   n=end;continue;
  }
  size_t begin=n++;if(std::isalpha(c)||c=='_')while(n<source.size()&&identifier(source[n]))n++;
  else if(c=='"'||c=='\'')return reject("string or character outside directives");
  tokens.push_back({source.substr(begin,n-begin),begin,n});
 }
 bool rectangles=std::any_of(tokens.begin(),tokens.end(),[](auto&t){return t.value=="sampler2DRect"||t.value.rfind("texture2DRect",0)==0;});
 if(!rectangles){out.supported=true;return out;}
 if(conditional)return reject("rectangle preprocessor macros/conditionals unsupported");
 if(version!=110&&version!=120)return reject("rectangle GLSL version unsupported");
 for(auto&t:tokens)if(t.value.rfind("_mine_rect_",0)==0)return reject("reserved lowering identifier collision");
 std::vector<Edit> edits;std::map<std::string,size_t> samplers;std::set<size_t> allowedNames;int depth=0;
 for(size_t n=0;n<tokens.size();n++){
  auto &t=tokens[n];if(t.value=="{")depth++;if(t.value=="}")depth--;
  if(t.value!="sampler2DRect")continue;
  if(depth!=0||n<1||tokens[n-1].value!="uniform"||n+2>=tokens.size()||tokens[n+2].value!=";")return reject("only global scalar rectangle uniforms supported");
  auto &name=tokens[n+1].value;if(name.empty()||!(std::isalpha((unsigned char)name[0])||name[0]=='_')||samplers.count(name))return reject("invalid or duplicate rectangle uniform");
  size_t index=out.samplers.size();samplers.emplace(name,index);out.samplers.push_back({name,"_mine_rect_inv_"+std::to_string(index)});allowedNames.insert(n+1);edits.push_back({t.begin,t.end,"sampler2D"});
 }
 if(out.samplers.empty())return reject("rectangle lookup without supported uniform");
 for(size_t n=0;n<tokens.size();n++){
  auto&t=tokens[n];if(t.value.rfind("texture2DRect",0)!=0)continue;
  if(t.value!="texture2DRect"||n+4>=tokens.size()||tokens[n+1].value!="("||!samplers.count(tokens[n+2].value)||tokens[n+3].value!=",")return reject("rectangle lookup signature unsupported");
  size_t end=n+4;int parens=0,brackets=0;
  for(;end<tokens.size();end++){
   auto&v=tokens[end].value;if(v=="(")parens++;else if(v==")"){if(parens==0)break;parens--;}else if(v=="[")brackets++;else if(v=="]")brackets--;
   if(v==","&&parens==0&&brackets==0)return reject("rectangle lookup arity unsupported");
   if(v==";")return reject("unterminated rectangle lookup");
  }
  if(end>=tokens.size()||end==n+4||parens||brackets)return reject("unbalanced rectangle lookup");
  // Nested rectangle lookups would overlap edits and can change sampler effects.
  for(size_t k=n+4;k<end;k++)if(tokens[k].value.rfind("texture2DRect",0)==0)return reject("nested rectangle lookup unsupported");
  size_t index=samplers.at(tokens[n+2].value);auto expression=source.substr(tokens[n+4].begin,tokens[end].begin-tokens[n+4].begin);
  // LINEAR: the same texel-space position expressed in normalized coordinates.
  // NEAREST: additionally snap to the selected texel centre (floor+0.5) so an
  // exact integer rectangle coordinate cannot round across a texel border.
  std::string coordinate;
  if(filter==RectFilter::Nearest)
   coordinate="((floor("+expression+")+.5) * "+out.samplers[index].inverseExtent+")";
  else
   coordinate="(("+expression+") * "+out.samplers[index].inverseExtent+")";
  edits.push_back({t.begin,tokens[end].end,"texture2D("+tokens[n+2].value+", "+coordinate+")"});allowedNames.insert(n+2);n=end;
 }
 for(size_t n=0;n<tokens.size();n++)if(samplers.count(tokens[n].value)&&!allowedNames.count(n))return reject("rectangle sampler escape or shadowing unsupported");
 std::string declarations;for(auto&s:out.samplers)declarations+="uniform vec2 "+s.inverseExtent+";\n";
 if(tokens.empty())return reject("empty source");edits.push_back({tokens[0].begin,tokens[0].begin,declarations});
 std::stable_sort(edits.begin(),edits.end(),[](auto&a,auto&b){return a.begin>b.begin||(a.begin==b.begin&&a.end>b.end);});
 for(auto&e:edits)out.source.replace(e.begin,e.end-e.begin,e.value);
 out.supported=true;out.changed=true;return out;
}
}
