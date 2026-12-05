#include "common.hpp"
#include <SDL.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <iostream>
#include <memory>
int main(int argc,char** argv) try {
  namespace ids=fixture::ids;
  auto assets=fixture::bundle(argc>1?fixture::external(argv[1]):fixture::embedded());
  auto body=manyfold::decode_mesh(assets.resolve(ids::mesh::id_body));
  auto sword=manyfold::decode_mesh(assets.resolve(ids::mesh::id_sword));
  auto rig=manyfold::decode_rig(assets.resolve(ids::rig::id_creature));
  manyfold::PoseSampler sampler(rig);
  if(SDL_Init(SDL_INIT_VIDEO)!=0) throw std::runtime_error(SDL_GetError());
  struct Quit { ~Quit(){SDL_Quit();} } quit;
  std::unique_ptr<SDL_Window,decltype(&SDL_DestroyWindow)> window(SDL_CreateWindow("Manyfold | T texture | E equipment | Space blend | arrows rotate",SDL_WINDOWPOS_CENTERED,SDL_WINDOWPOS_CENTERED,900,600,0),SDL_DestroyWindow);
  if(!window) throw std::runtime_error(SDL_GetError());
  std::unique_ptr<SDL_Renderer,decltype(&SDL_DestroyRenderer)> renderer(SDL_CreateRenderer(window.get(),-1,SDL_RENDERER_ACCELERATED|SDL_RENDERER_PRESENTVSYNC),SDL_DestroyRenderer);
  if(!renderer) throw std::runtime_error(SDL_GetError());
  auto texture=[&](auto id){
    auto image=manyfold::decode_image(assets.resolve(id));
    auto t=std::unique_ptr<SDL_Texture,decltype(&SDL_DestroyTexture)>(SDL_CreateTexture(renderer.get(),SDL_PIXELFORMAT_RGBA32,SDL_TEXTUREACCESS_STATIC,image.width,image.height),SDL_DestroyTexture);
    if(!t || SDL_UpdateTexture(t.get(),nullptr,image.pixels().data(),image.width*4)!=0) throw std::runtime_error(SDL_GetError());
    return t;
  };
  auto grey=texture(ids::texture::id_grey),red=texture(ids::texture::id_red),steel=texture(ids::texture::id_steel);
  bool running=true,variant=false,armed=true,wave=false;
  float blend=0,rotation=0;
  auto start=SDL_GetTicks64(),last=start;
  while(running) {
    SDL_Event e; while(SDL_PollEvent(&e)) {
      if(e.type==SDL_QUIT) running=false;
      if(e.type==SDL_KEYDOWN && !e.key.repeat) switch(e.key.keysym.sym) {
        case SDLK_ESCAPE: running=false;break;
        case SDLK_t: variant=!variant;break;
        case SDLK_e: armed=!armed;break;
        case SDLK_SPACE: wave=!wave;break;
        case SDLK_LEFT: rotation-=0.2f;break;
        case SDLK_RIGHT: rotation+=0.2f;break;
      }
    }
    auto now=SDL_GetTicks64(); float dt=std::min(0.1f,float(now-last)/1000);last=now;
    blend=std::clamp(blend+(wave?dt*3:-dt*3),0.f,1.f);
    auto pose=sampler.evaluate(rig.clip("idle"),rig.clip("wave"),float((now-start)%1000)/1000,blend);
    SDL_SetRenderDrawColor(renderer.get(),24,30,42,255);SDL_RenderClear(renderer.get());
    auto draw=[&](const auto& mesh,SDL_Texture* tex,const ozz::math::Float4x4& model) {
      std::vector<SDL_Vertex> vertices;
      for(const auto& v:mesh) {
        auto p=ozz::math::TransformPoint(model,ozz::math::simd_float4::Load(v.position[0],v.position[1],v.position[2],1));
        float q[4];ozz::math::StorePtrU(p,q);
        vertices.push_back({{450+150*(q[0]*std::cos(rotation)+q[2]*std::sin(rotation)),300-150*q[1]},{255,255,255,255},{v.uv[0],v.uv[1]}});
      }
      if(SDL_RenderGeometry(renderer.get(),tex,vertices.data(),static_cast<int>(vertices.size()),nullptr,0)!=0) throw std::runtime_error(SDL_GetError());
    };
    draw(body,variant?red.get():grey.get(),pose[0]);
    auto arm=pose[1]*ozz::math::Float4x4::FromAffine(ozz::math::simd_float4::Load(0.3f,0,0,0),ozz::math::simd_float4::Load(0,0,0,1),ozz::math::simd_float4::Load(0.6f,0.18f,1,0));
    draw(body,variant?red.get():grey.get(),arm);
    if(armed) {const auto& s=rig.sockets.front();draw(sword,steel.get(),pose[s.joint]*ozz::math::Float4x4::FromAffine(s.local));}
    SDL_RenderPresent(renderer.get());
  }
  return 0;
} catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
