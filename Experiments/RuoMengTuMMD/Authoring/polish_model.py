"""Candidate D: sculpted eyelids, swept hair layers and tailored garment detail.

Consumes candidate B (the output of refine_model.py). Geometry, painted colors,
UVs and neutral pose are edited together; all 125 bones and face shapes remain.
"""
from pathlib import Path
import bpy,bmesh,math,os,sys,json,struct
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
sys.dont_write_bytecode=True
sys.path.insert(0,str(Path(__file__).resolve().parent))
from face_paint import paint_face

ROOT=Path(__file__).resolve().parents[3]
WORK=Path(os.environ['RMT_MODEL_WORKSPACE']).resolve()
assert WORK.is_relative_to(ROOT/'Test')
OUT=WORK/'output/route-a/rigged';OUT.mkdir(parents=True,exist_ok=True)
from character_art import artwork, pigment, fringe, eyes, hood, sleeve_art, finish_shoes, tile, painted_material
atlas_art=artwork(ROOT,OUT)
source=Path(os.environ.get('RMT_MODEL_INPUT',str(OUT/'RuoMengTu-Rigged.blend')))
bpy.ops.wm.open_mainfile(filepath=str(source))
rig=next(o for o in bpy.context.scene.objects if o.type=='ARMATURE')
assert ' B;' in rig.get('candidate',''),'Expected a freshly refined candidate B.'
face=bpy.data.objects['RuoMengTu_Face']
collection=bpy.data.collections['Editable clothing and hair pieces']
collection.hide_viewport=False;collection.hide_render=False
pieces=list(collection.objects)
for ob in pieces:ob.hide_render=False;ob.hide_set(False)

def lin(c):return c/12.92 if c<.04045 else ((c+.055)/1.055)**2.4
def to_srgb(c):return 12.92*c if c<=.0031308 else 1.055*c**(1/2.4)-.055
def material(name,rgb):
    m=bpy.data.materials.new(name);m.use_nodes=True
    m.node_tree.nodes.get('Principled BSDF').inputs['Base Color'].default_value=tuple(lin(v) for v in rgb)+(1,)
    return m
HAIR=material('Ruo_HairC',( .955,.925,.885))
NAVY=material('Ruo_ClothC',(.15,.165,.23))
SOLE=material('Ruo_SoleC',(.91,.90,.88))
STITCH=material('Ruo_StitchC',(.69,.67,.65))

def bind(ob,bone):
    g=ob.vertex_groups.new(name=bone);g.add(list(range(len(ob.data.vertices))),1,'REPLACE')
    ob.parent=rig;mod=ob.modifiers.new('Skeletal binding','ARMATURE');mod.object=rig

def grid(name,rows,cols,fn,mat,bone):
    verts=[fn(j/rows,i/cols) for j in range(rows+1) for i in range(cols+1)]
    faces=[]
    for j in range(rows):
        for i in range(cols):
            a=j*(cols+1)+i;faces.append((a,a+1,a+cols+2,a+cols+1))
    data=bpy.data.meshes.new(name);data.from_pydata(verts,[],faces);data.update()
    ob=bpy.data.objects.new(name,data);bpy.context.scene.collection.objects.link(ob)
    data.materials.append(mat)
    for p in data.polygons:p.use_smooth=True
    bind(ob,bone);pieces.append(ob);return ob

def curve(name,points,radius,mat,bone):
    data=bpy.data.curves.new(name,'CURVE');data.dimensions='3D';data.bevel_depth=radius;data.bevel_resolution=2
    sp=data.splines.new('POLY');sp.points.add(len(points)-1)
    for p,co in zip(sp.points,points):p.co=(*co,1)
    ob=bpy.data.objects.new(name,data);bpy.context.scene.collection.objects.link(ob);data.materials.append(mat)
    bpy.ops.object.select_all(action='DESELECT');ob.select_set(True);bpy.context.view_layer.objects.active=ob;bpy.ops.object.convert(target='MESH')
    bind(ob,bone);return ob

def delete(ob):
    if ob in pieces:pieces.remove(ob)
    bpy.data.objects.remove(ob,do_unlink=True)

# Recover solid hardware separately. It must never be packed into subpixel UV
# islands: tiny zipper and lace geometry uses constant colors, not an atlas.
old=bpy.data.objects['RuoMengTu_RefinedClothingHairDetails']
hardware=old.copy();hardware.data=old.data.copy();hardware.name='RuoMengTu_PolishedHardware'
bpy.context.scene.collection.objects.link(hardware)
atlas_ids={i for i,m in enumerate(hardware.data.materials) if 'RefinedPaintAtlas' in m.name}
bm=bmesh.new();bm.from_mesh(hardware.data)
bmesh.ops.delete(bm,geom=[f for f in bm.faces if f.material_index in atlas_ids],context='FACES')
# Remove the old collar's solid outline as well as its painted lapel; keeping
# this detached seam produced two floating wings beside the new hood.
fold_ids={i for i,m in enumerate(hardware.data.materials) if 'RefinedFoldLight' in m.name}
bmesh.ops.delete(bm,geom=[f for f in bm.faces if f.material_index in fold_ids and all(1.42<v.co.z<1.48 and v.co.y<-.075 for v in f.verts)],context='FACES')
bmesh.ops.delete(bm,geom=[v for v in bm.verts if not v.link_faces],context='VERTS')
bm.to_mesh(hardware.data);bm.free();delete(old)

# Eye sockets and lids are warped together with the surrounding skin. The
# affine map is applied to every shape key, preserving closed-eye topology.
for key in face.data.shape_keys.key_blocks:
    for v in key.data:
        p=v.co;sign=1 if p.x>=0 else -1;dx=p.x-sign*.063;dz=p.z-1.607
        mask=math.exp(-(dx/.042)**4-(dz/.038)**4)*max(0,min(1,(-p.y-.025)/.040))
        p.x+=dx*.20*mask
        # Open the almond silhouette while lifting its outer corners.
        p.z+=dz*.24*mask+sign*dx*.10*mask
skin_ids={i for poly in face.data.polygons if poly.material_index==3 for i in poly.vertices}
for key in face.data.shape_keys.key_blocks:
    for i in skin_ids:
        p=key.data[i].co;sign=1 if p.x>=0 else -1
        temple=math.exp(-((p.z-1.633)/.055)**2-((abs(p.x)-.110)/.035)**2)
        p.x+=sign*.022*temple
        p.y-=.020*temple*max(0,min(1,(p.y+.10)/.08))
for v,p in zip(face.data.vertices,face.data.shape_keys.key_blocks[0].data):v.co=p.co
# Keep the upper lash on the visible side of the enlarged skin socket. Apply
# the correction to every expression, rather than adding static lash geometry.
lash_ids={i for poly in face.data.polygons if poly.material_index in [6,7] for i in poly.vertices}
for key in face.data.shape_keys.key_blocks:
    for i in lash_ids:
        p=key.data[i].co
        p.y-=.007*max(0,min(1,(p.z-1.604)/.022))
for v,p in zip(face.data.vertices,face.data.shape_keys.key_blocks[0].data):v.co=p.co
# Replace the generated iris image with a repeatable painted brown iris atlas.
# Keep its existing alpha exactly, retaining the established UV island edges.
mat=face.data.materials[1]
image_node=next(n for n in mat.node_tree.nodes if n.type=='TEX_IMAGE' and n.image)
original=image_node.image;w,h=original.size
pixels=np.empty(w*h*4,dtype=np.float32);original.pixels.foreach_get(pixels);pixels=pixels.reshape(h,w,4)
u=(np.arange(w,dtype=np.float32)+.5)/w;v=(np.arange(h,dtype=np.float32)+.5)/h
x=((u%.5)-.25)/.154;y=(v-.505)/.323
xx,yy=np.meshgrid(x,y);radius=np.sqrt(xx*xx+yy*yy);angle=np.arctan2(yy,xx)
blend=np.clip((yy+.85)/1.8,0,1)
bottom=np.array([.65,.405,.30],np.float32);top=np.array([.23,.105,.085],np.float32)
rgb=bottom[None,None,:]*(1-blend[:,:,None])+top[None,None,:]*blend[:,:,None]
fiber=(.012*np.sin(angle*31+radius*7)+.010*np.sin(angle*53-radius*9))*np.clip(radius-.30,0,1)
rgb+=fiber[:,:,None]
rim=np.clip((radius-.82)/.15,0,1)
rgb=rgb*(1-rim[:,:,None]*.70)+np.array([.12,.065,.055])*(rim[:,:,None]*.70)
pupil=np.clip((1-(xx/.245)**2-(yy/.46)**2)*14,0,1)
rgb=rgb*(1-pupil[:,:,None])+np.array([.115,.052,.043])*pupil[:,:,None]
highlight=np.clip((1-((xx+.29)/.13)**2-((yy-.37)/.135)**2)*8,0,1)
rgb=rgb*(1-highlight[:,:,None])+np.array([1,.985,.94])*highlight[:,:,None]
glint=np.clip((1-((xx-.24)/.06)**2-((yy+.43)/.055)**2)*5,0,1)*.65
rgb=rgb*(1-glint[:,:,None])+np.array([1,.85,.68])*glint[:,:,None]
rgb=np.clip(rgb,0,1)
# Generated image pixel buffers contain encoded image values, unlike the
# shader's linear vertex colors. Converting here twice makes the iris black.
pixels[:,:,:3]=rgb
iris=bpy.data.images.new('Ruo_BrownIrisPaintC',width=w,height=h,alpha=True)
iris.colorspace_settings.name='sRGB';iris.pixels.foreach_set(pixels.ravel())
iris.filepath_raw=str(OUT/'iris-paint-c.png');iris.file_format='PNG';iris.save();iris.pack();image_node.image=iris
for slot in [6,7]:
    original_material=face.data.materials[slot]
    source_image=next(n.image for n in original_material.node_tree.nodes if n.type=='TEX_IMAGE' and n.image)
    iw,ih=source_image.size;rgba=np.empty(iw*ih*4,dtype=np.float32);source_image.pixels.foreach_get(rgba);rgba=rgba.reshape(ih,iw,4)
    luminance=rgba[:,:,:3]@np.array([.2126,.7152,.0722],dtype=np.float32)
    ink=np.clip((.50-luminance)/.16,0,1)
    blue=(rgba[:,:,2]>rgba[:,:,0]*1.12)&(rgba[:,:,1]>rgba[:,:,0]*1.10)
    ink[blue]=0
    rgba[:,:,3]*=ink;rgba[:,:,:3]=[.22,.12,.10]
    painted=bpy.data.images.new('Ruo_EyelashPaintC_'+str(slot),width=iw,height=ih,alpha=True)
    painted.colorspace_settings.name='sRGB';painted.pixels.foreach_set(rgba.ravel())
    painted.filepath_raw=str(OUT/('eyelash-paint-c-'+str(slot)+'.png'));painted.file_format='PNG';painted.save();painted.pack()
    eye_mat=material('Ruo_Eyeline_C'+str(slot),(1,1,1))
    nodes=eye_mat.node_tree.nodes;p=nodes.get('Principled BSDF');tex=nodes.new('ShaderNodeTexImage');tex.image=painted
    eye_mat.node_tree.links.new(tex.outputs['Color'],p.inputs['Base Color']);eye_mat.node_tree.links.new(tex.outputs['Alpha'],p.inputs['Alpha'])
    eye_mat.surface_render_method='DITHERED';eye_mat.use_backface_culling=False
    face.data.materials[slot]=eye_mat
# Taper the jaw and shorten the exposed neck across all facial expressions.
for key in face.data.shape_keys.key_blocks:
    for point in key.data:
        p=point.co
        p.x*=1-.21*max(0,min(1,(1.60-p.z)/.085))
        p.z-=.005
for v,p in zip(face.data.vertices,face.data.shape_keys.key_blocks[0].data):v.co=p.co
paint_face(face,OUT,reshape=False,artwork=atlas_art)
brow_ids={i for poly in face.data.polygons if poly.material_index==5 for i in poly.vertices}
for key in face.data.shape_keys.key_blocks:
    for i in brow_ids:key.data[i].co.z-=.012
for v,p in zip(face.data.vertices,face.data.shape_keys.key_blocks[0].data):v.co=p.co
eyes(face,atlas_art,OUT)

# The old bangs formed seven evenly spaced teeth. The replacement consists of
# overlapping swept locks with differing lengths, roots and tapered sections.
for ob in list(pieces):
    if any(s in ob.name for s in ['Fringe_','TempleFine_']):delete(ob)
spec=[(-.139,1.542,-.022,.015),(-.114,1.578,-.024,.019),(-.087,1.617,-.023,.020),
      (-.061,1.641,-.020,.019),(-.041,1.623,-.016,.014),(-.017,1.655,-.012,.017),
      (.014,1.630,-.010,.018),(.035,1.599,-.008,.017),(.065,1.619,-.003,.020),
      (.092,1.633,.005,.018),(.119,1.582,.012,.017),(.144,1.530,.020,.014)]
for i,(endx,endz,rootx,width) in enumerate(spec):
    controls=[Vector((rootx,-.037,1.823)),Vector((rootx*.6+endx*.25,-.116,1.792)),Vector((endx*.95,-.132,1.703)),Vector((endx,-.115,endz))]
    def lock(t,u,ctrl=controls,width=width):
        a,b,c,d=ctrl;p=a*(1-t)**3+b*3*(1-t)**2*t+c*3*(1-t)*t*t+d*t**3
        tangent=(3*(b-a)*(1-t)**2+6*(c-b)*(1-t)*t+3*(d-c)*t*t).normalized()
        front=Vector((0,-1,0));side=tangent.cross(front).normalized()
        size=width*math.sin(math.pi*t)**.78+.0025*(1-t)**6
        th=u*math.tau
        return p+side*(size*math.cos(th))+front*(.0038*math.sin(th)*math.sin(math.pi*t)**.4)
    ob=grid('RuoMengTu_FringeC_%02d'%i,56,20,lock,HAIR,'J_Bip_C_Head')
    strand=ob.data.attributes.new(name='RuoStrandAcross',type='FLOAT',domain='POINT')
    for j,data in enumerate(strand.data):data.value=math.cos((j%21)/20*math.tau)
    # Reuse the seven established fringe chains rather than adding bones.
    ob.vertex_groups.clear();chain=min(6,round(i*6/11));head=ob.vertex_groups.new(name='J_Bip_C_Head')
    a=ob.vertex_groups.new(name='Ruo_Hair_Fringe_%02d_1'%chain);b=ob.vertex_groups.new(name='Ruo_Hair_Fringe_%02d_2'%chain)
    for j in range(57):
        t=j/56;ids=list(range(j*21,(j+1)*21));wa=max(0,1-abs(t-.47)/.48);wb=max(0,(t-.48)/.52);wh=max(0,1-wa-wb);total=wa+wb+wh
        for group,weight in [(head,wh),(a,wa),(b,wb)]:
            if weight>0:group.add(ids,weight/total,'REPLACE')

# Foreground side locks overlap the shorter bob, curling inward at the
# cheek. Unequal tips avoid a single solid helmet silhouette.
for sign in [-1,1]:
    for layer in range(2):
        controls=[Vector((sign*(.045+layer*.012),-.026,1.815)),
                  Vector((sign*(.153+layer*.009),-.105,1.765)),
                  Vector((sign*(.170+layer*.006),-.126+layer*.009,1.548)),
                  Vector((sign*(.106+layer*.016),-.109+layer*.009,1.526+layer*.018))]
        def side_lock(t,u,ctrl=controls,layer=layer):
            a,b,c,d=ctrl;p=a*(1-t)**3+b*3*(1-t)**2*t+c*3*(1-t)*t*t+d*t**3
            width=(.012-layer*.002)*math.sin(math.pi*t)**.75
            return p+Vector((width*math.cos(u*math.tau),.0025*math.sin(u*math.tau)*math.sin(math.pi*t),0))
        ob=grid('RuoMengTu_TempleLayerD_%s_%s'%(sign,layer),56,16,side_lock,HAIR,'J_Bip_C_Head')
        across=ob.data.attributes.new(name='RuoStrandAcross',type='FLOAT',domain='POINT')
        for j,data in enumerate(across.data):data.value=math.cos((j%17)/16*math.tau)

for ob in pieces:
    if 'BobHair' in ob.name:
        for p in ob.data.vertices:p.co.x*=.978
    elif 'BobLock' in ob.name:
        # Stagger tips gently and turn their lower ends away from the cheeks.
        index=int(ob.name.rsplit('_',1)[-1]);shift=.023*math.sin(index*1.37)+.009*math.cos(index*.65)
        for p in ob.data.vertices:
            t=max(0,min(1,(1.64-p.co.z)/.15));p.co.z+=(shift+.014)*t;p.co.x*=1+.015*t

# Seat the long locks against the cheek. At oblique views their former flat
# front plane stood away from the head and exposed a background wedge.
for ob in pieces:
    if not any(k in ob.name for k in ['Fringe','Temple','BobLock']):continue
    for v in ob.data.vertices:
        p=v.co
        if abs(p.x)>.090 and p.y<-.070:
            edge=max(0,min(1,(abs(p.x)-.090)/.030));edge=edge*edge*(3-2*edge)
            depth=max(0,min(1,(-p.y-.070)/.020));depth=depth*depth*(3-2*depth)
            t=max(0,min(1,(1.70-p.z)/.10))*edge*depth
            p.y+=.035*t;p.x*=1-.060*t

# Low-top sneaker proportions. The original thick sole is compressed while
# all eyelets, lace crossings, canvas panels and toe geometry follow the map.
def footmap(p):
    q=p.copy()
    if q.z<.19:
        q.z=q.z*.55 if q.z<.043 else q.z-.01935
        q.y=-.03+(q.y+.03)*.93
    return q
skin=next(o for o in pieces if o.name=='RuoMengTu_BodySkin')
old_tint=skin.data.color_attributes['RuoRefinedPaint']
shoe_ids=set()
for loop in skin.data.loops:
    rgb=[to_srgb(c) for c in old_tint.data[loop.index].color[:3]]
    p=skin.data.vertices[loop.vertex_index].co
    if p.z<.125 or (p.z<.16 and p.y<-.02) or (p.z<.19 and rgb[0]-rgb[1]<.055):shoe_ids.add(loop.vertex_index)
shoe_attribute=skin.data.attributes.new(name='RuoShoeC',type='FLOAT',domain='POINT')
for i in shoe_ids:shoe_attribute.data[i].value=1
for i in shoe_ids:skin.data.vertices[i].co=footmap(skin.data.vertices[i].co)
for ob in pieces:
    if 'Sneaker' in ob.name:
        for v in ob.data.vertices:v.co=footmap(v.co)
for v in hardware.data.vertices:
    if v.co.z<.19:v.co=footmap(v.co)

for sign in [-1,1]:
    bone='J_Bip_'+('L' if sign>0 else 'R')+'_Foot';cx=sign*.082
    # A curved rubber toe cap and a thin rolled sole rim read independently.
    def toe(t,u,cx=cx):
        angle=math.pi+u*math.pi
        return (cx+.046*math.cos(angle)*(.98-.12*t),-.074+.053*math.sin(angle),.022+t*.034+.006*math.sin(u*math.pi))
    grid('RuoMengTu_SneakerToeCapC_'+str(sign),10,44,toe,SOLE,bone)
    points=[(cx+.0465*math.cos(math.pi+j*math.pi/64),-.074+.0538*math.sin(math.pi+j*math.pi/64),.057+.006*math.sin(j*math.pi/64)) for j in range(65)]
    part=curve('RuoMengTu_ToeCapStitchC_'+str(sign),points,.0010,STITCH,bone)
    # Constant-color stitching is retained outside the texture atlas.
    bpy.ops.object.select_all(action='DESELECT');hardware.select_set(True);part.select_set(True);bpy.context.view_layer.objects.active=hardware;bpy.ops.object.join()

# Softer garment geometry with several angular fold planes. Keep collar seams
# thick enough to survive the small live window, and remove the narrow flap.
for ob in list(pieces):
    if any(k in ob.name for k in ['FoldedHoodLapel_','HoodFoldEdge_']):delete(ob)
for sign in [-1,1]:
    def collar(t,u,s=sign):
        x=s*(.025+.120*t);y=-.092+.055*t
        z=1.435+.020*math.sin(math.pi*t)-.040*t
        width=.014+.020*math.sin(math.pi*t)
        return (x,y+(u-.5)*width,z+(u-.5)*width*.75)
    grid('RuoMengTu_RolledHoodC_'+str(sign),48,12,collar,NAVY,'J_Bip_C_UpperChest')

coat=next(o for o in pieces if o.name=='RuoMengTu_QuadHoodie')
for v in coat.data.vertices:
    p=v.co
    if p.z>1.407 and p.y<-.015:
        p.z-=.014*min(1,(p.z-1.407)/.045)*min(1,(-p.y-.015)/.035)
coat.data.update()

def distance(p,a,b):
    delta=b-a;t=max(0,min(1,(p-a).dot(delta)/delta.length_squared));return (p-a-delta*t).length,t
crease_paths=[(.022,.881,.132,.949,.010),(.080,.894,.192,.875,.010),(.153,.945,.184,1.132,.011),(.100,1.11,.178,1.35,.013)]

# Additional asymmetric tension folds, modelled into the continuous coat.
# The broad ridge and narrow valley share the same paths as their paint.
tailored=[(.032,.914,.117,.967,.014),(.108,.921,.185,.963,.012),
          (.158,1.100,.191,1.246,.010)]
bm=bmesh.new();bm.from_mesh(coat.data)
bmesh.ops.subdivide_edges(bm,edges=list(bm.edges),cuts=1,use_grid_fill=True)
bm.to_mesh(coat.data);bm.free()
for v in coat.data.vertices:
    p=v.co;front=max(0,min(1,(-p.y-.015)/.060))
    for x1,z1,x2,z2,width in tailored:
        offset=.009 if p.x<0 else 0
        d,t=distance(Vector((abs(p.x),p.z+offset)),Vector((x1,z1)),Vector((x2,z2)))
        p.y-=.0045*math.exp(-(d/width)**2)*math.sin(math.pi*t)**.7*front
coat.data.update()

# Fine canvas seams and hanging lace ends have their own solid material, so
# they survive texture minification without jagged dark atlas fringes.
for sign in [-1,1]:
    cx=sign*.082;bone='J_Bip_'+('L' if sign>0 else 'R')+'_Foot'
    for side in [-1,1]:
        points=[footmap(Vector((cx+side*(.031-.005*t),-.097+t*.078,.075+t*.055))) for t in [j/40 for j in range(41)]]
        part=curve('RuoMengTu_SneakerDoubleSeamD_%s_%s'%(sign,side),points,.00065,STITCH,bone)
        bpy.ops.object.select_all(action='DESELECT');hardware.select_set(True);part.select_set(True);bpy.context.view_layer.objects.active=hardware;bpy.ops.object.join()
        points=[footmap(Vector((cx+side*(.005+.012*t),-.023-.032*t,.129-.018*t+.003*math.sin(math.pi*t)))) for t in [j/24 for j in range(25)]]
        part=curve('RuoMengTu_SneakerLaceTailD_%s_%s'%(sign,side),points,.0013,SOLE,bone)
        bpy.ops.object.select_all(action='DESELECT');hardware.select_set(True);part.select_set(True);bpy.context.view_layer.objects.active=hardware;bpy.ops.object.join()

# Repaint the retained pieces in a consistent palette, with narrow seam tones
# and broad light/dark cloth planes rather than a uniform dark cylinder.
for ob in pieces:
    if ob.type!='MESH':continue
    bm=bmesh.new();bm.from_mesh(ob.data)
    bmesh.ops.remove_doubles(bm,verts=list(bm.verts),dist=.000002)
    bmesh.ops.recalc_face_normals(bm,faces=list(bm.faces));bm.to_mesh(ob.data);bm.free();ob.data.update()
    oldcolors=ob.data.color_attributes.get('RuoRefinedPaint')
    previous=[c.color[:] for c in oldcolors.data] if oldcolors and oldcolors.domain=='CORNER' else None
    for attr in list(ob.data.color_attributes):ob.data.color_attributes.remove(attr)
    color=ob.data.color_attributes.new(name='RuoPolishedPaint',type='FLOAT_COLOR',domain='CORNER')
    name=ob.name
    for loop in ob.data.loops:
        v=ob.data.vertices[loop.vertex_index];p=ob.matrix_world@v.co;n=v.normal
        rgb=[to_srgb(c) for c in previous[loop.index][:3]] if previous else [.95,.925,.89]
        if any(k in name for k in ['BobHair','BobLock','Temple','Fringe']):
            if 'FringeC' in name or 'TempleLayerD' in name:
                across=ob.data.attributes['RuoStrandAcross'].data[loop.vertex_index].value
                edge=.17*max(0,min(1,(abs(across)-.58)/.42))**1.4
                highlight=.028*math.exp(-((across+.18)/.27)**2)
                rgb=[.96-edge+highlight,.928-edge*.92+highlight,.885-edge*.80+highlight]
            else:
                # Preserve the earlier lock-by-lock paint rather than washing
                # the entire crown into a single ivory helmet.
                rgb=[min(1,c*1.015) for c in rgb]
        elif 'QuadHoodie' in name:
            rgb=[.155,.17,.233];shade=.90+.14*max(0,-n.y)
            for x1,z1,x2,z2,width in crease_paths+tailored:
                d,t=distance(Vector((abs(p.x),p.z)),Vector((x1,z1)),Vector((x2,z2)))
                strength=math.sin(math.pi*t)**.5
                shade-=.40*math.exp(-(d/width)**4)*strength
                d2,_=distance(Vector((abs(p.x)+.010,p.z)),Vector((x1,z1)),Vector((x2,z2)))
                shade+=.32*math.exp(-(d2/(width*.7))**2)*strength
            shade-=.13*math.exp(-((p.z-.872)/.020)**2)
            rgb=[c*shade for c in rgb]
        elif 'Sleeve_' in name and 'Cuff' not in name:
            # More angular gathers at the cuff, quieter cloth at the shoulder.
            s=1 if p.x>0 else -1;local=abs(p.x)-.315
            gather=math.exp(-(local/.070)**2)
            wave=math.sin(p.z*61+abs(p.x)*29)
            shade=.89+.22*max(0,-n.y)+.22*wave*gather
            rgb=[.15*shade,.165*shade,.23*shade]
        elif 'RolledHoodC' in name:
            shade=.80+.35*max(0,n.z)+.10*max(0,-n.y);rgb=[.15*shade,.165*shade,.23*shade]
        elif 'Sneaker' in name:
            shade=.90+.08*max(0,n.z)-.06*max(0,n.y);rgb=[.95*shade,.94*shade,.925*shade]
        elif 'BodySkin' in name and ob.data.attributes['RuoShoeC'].data[loop.vertex_index].value>.5:
            shade=.87+.11*max(0,n.z);rgb=[.95*shade,.94*shade,.925*shade]
        elif 'BodySkin' in name and p.z<.9:
            inner=max(0,1-abs(abs(p.x)-.052)/.025)*max(0,-n.y)
            knee=math.exp(-((p.z-.49)/.035)**2)*max(0,-n.y)
            rgb=[min(1,rgb[0]+.015),rgb[1]-.018*inner-.008*knee,rgb[2]-.013*inner]
        rgb=pigment(atlas_art,name,p,n,rgb)
        rgb=[max(0,min(1,c)) for c in rgb];color.data[loop.index].color=tuple(lin(c) for c in rgb)+(1,)
    paint=bpy.data.materials.new('RuoPaintC_'+name);paint.use_nodes=True;nodes=paint.node_tree.nodes;nodes.clear()
    vc=nodes.new('ShaderNodeVertexColor');vc.layer_name=color.name;emit=nodes.new('ShaderNodeEmission');out=nodes.new('ShaderNodeOutputMaterial')
    paint.node_tree.links.new(vc.outputs['Color'],emit.inputs['Color']);paint.node_tree.links.new(emit.outputs[0],out.inputs[0])
    ob.data.materials.clear();ob.data.materials.append(paint)
    for p in ob.data.polygons:p.material_index=0;p.use_smooth=True

# Hair gets a dedicated atlas so ivory tips never sample navy cloth islands.
# Fractional padding exceeds twice the bake margin.
def bake_group(group,label,resolution,padding,margin):
    bpy.ops.object.select_all(action='DESELECT');duplicates=[]
    for ob in group:
        duplicate=ob.copy();duplicate.data=ob.data.copy();bpy.context.scene.collection.objects.link(duplicate);duplicate.select_set(True);duplicates.append(duplicate)
        if collection not in ob.users_collection:
            for coll in list(ob.users_collection):coll.objects.unlink(ob)
            collection.objects.link(ob)
        ob.hide_render=True
    bpy.context.view_layer.objects.active=duplicates[0];bpy.ops.object.join();result=bpy.context.object
    result.name='RuoMengTu_Painted'+label+'C'
    for uv in list(result.data.uv_layers):result.data.uv_layers.remove(uv)
    bpy.ops.object.mode_set(mode='EDIT');bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(65),island_margin=padding,margin_method='FRACTION')
    bpy.ops.object.mode_set(mode='OBJECT')
    atlas=bpy.data.images.new('Ruo_Polished'+label+'AtlasC',width=resolution,height=resolution,alpha=False);atlas.colorspace_settings.name='sRGB'
    for mat in result.data.materials:
        node=mat.node_tree.nodes.new('ShaderNodeTexImage');node.image=atlas;mat.node_tree.nodes.active=node
    scene=bpy.context.scene;scene.render.engine='CYCLES';scene.cycles.samples=1;scene.render.bake.margin=margin
    print('Baking candidate F',label,len(result.data.vertices),'vertices',flush=True);bpy.ops.object.bake(type='EMIT')
    atlas.filepath_raw=str(OUT/('polished-'+label.lower()+'-atlas-c.png'));atlas.file_format='PNG';atlas.save();atlas.pack()
    final=material('Ruo_RefinedPaintAtlasC_'+label,(1,1,1));tex=final.node_tree.nodes.new('ShaderNodeTexImage');tex.image=atlas
    final.node_tree.links.new(tex.outputs['Color'],final.node_tree.nodes.get('Principled BSDF').inputs['Base Color'])
    result.data.materials.clear();result.data.materials.append(final)
    for p in result.data.polygons:p.material_index=0
    return result
hair_pieces=[o for o in pieces if any(k in o.name for k in ['Fringe','Temple','BobHair','BobLock'])]
body_pieces=[o for o in pieces if o not in hair_pieces]
for ob in list(hair_pieces):
    if 'FringeC' in ob.name:
        hair_pieces.remove(ob);delete(ob)
sleeves=[]
sleeve_mat=painted_material('Ruo_RefinedPaintAtlas_PaintedSleeve',tile(atlas_art,(501,0,703,282),'PaintedSleeve',OUT))
for ob in list(body_pieces):
    if 'Sleeve_' in ob.name and 'Cuff' not in ob.name and 'Rib' not in ob.name:
        copy=ob.copy();copy.data=ob.data.copy();bpy.context.scene.collection.objects.link(copy)
        sleeves.append(sleeve_art(copy,atlas_art,OUT,sleeve_mat))
        body_pieces.remove(ob);ob.hide_render=True
body=bake_group(body_pieces,'Body',4096,.003,4)
hair=bake_group(hair_pieces,'Hair',2048,.004,3)
collection.hide_render=True;collection.hide_viewport=True
bpy.ops.object.select_all(action='DESELECT')
front_locks=fringe(atlas_art,OUT,rig)
hood_panel=hood(atlas_art,OUT,rig)
for ob in [body,hair,hardware,front_locks,hood_panel]+sleeves:ob.select_set(True)
bpy.context.view_layer.objects.active=body;bpy.ops.object.join();body.name='RuoMengTu_RefinedClothingHairDetails'
# Lower and narrow the outstretched arms, and bring volume into the
# upper legs. Use one rest-space map for hardware, clothing and joints.
def silhouette(p):
    q=p.copy()
    arm=min(1,max(0,(abs(q.x)-.145)/.23))*min(1,max(0,(1.49-q.z)/.12))*min(1,max(0,(q.z-.79)/.12))
    q.x*=1-.080*arm
    q.z-=.035*arm
    if .16<q.z<.89 and abs(q.x)<.16:
        center=.082 if q.x>0 else -.082
        q.x=center+(q.x-center)*(1+.17*math.sin(math.pi*(q.z-.16)/.73))
    if .76<q.z<.90 and abs(q.x)<.25:
        band=math.exp(-((q.z-.832)/.040)**4)
        q.z+=(q.z-.832)*.58*band
        q.x*=1+.055*band
    # Splay the relaxed hands outward from the cuff, keeping wrist continuity.
    side=1 if q.x>0 else -1
    if abs(q.x)>.345 and .78<q.z<1.04:
        # Blend over the cuff only. All fingers share one wrist rotation,
        # preserving the joints and spacing within the articulated hand.
        amount=min(1,max(0,(abs(q.x)-.345)/.050))
        pivot=Vector((side*.403,-.013,.989))
        offset=q-pivot
        roll=-side*.58*amount
        axis=Vector((side*.74,0,-.67)).normalized()
        offset=offset*math.cos(roll)+axis.cross(offset)*math.sin(roll)+axis*axis.dot(offset)*(1-math.cos(roll))
        angle=math.radians(40)*amount
        dx=side*offset.x
        q.x=pivot.x+side*(dx*math.cos(angle)-offset.z*math.sin(angle))
        q.z=pivot.z+dx*math.sin(angle)+offset.z*math.cos(angle)
        q.y=pivot.y+offset.y
    if .82<q.z<1.46 and abs(q.x)<.28:
        width=math.exp(-((q.z-.93)/.20)**2)*min(1,(q.z-.82)/.045)*min(1,(.28-abs(q.x))/.045)
        q.x*=1+.13*width*min(1,abs(q.x)/.14)
    if q.z<.14:
        q.z*=.85-.21*min(1,max(0,(-q.y-.045)/.075))
    return q
for v in body.data.vertices:v.co=silhouette(v.co)
body.data.update()
finish_shoes(body,atlas_art,OUT)
bpy.ops.object.select_all(action='DESELECT');rig.select_set(True);bpy.context.view_layer.objects.active=rig
bpy.ops.object.mode_set(mode='EDIT')
for bone in rig.data.edit_bones:
    bone.head=silhouette(bone.head);bone.tail=silhouette(bone.tail)
bpy.ops.object.mode_set(mode='OBJECT')
for ob in [face,body]:
    for attr in list(ob.data.color_attributes):ob.data.color_attributes.remove(attr)
# Export independently movable head surfaces with their original skin weights.
bpy.ops.object.select_all(action='DESELECT');body.select_set(True);bpy.context.view_layer.objects.active=body
head_groups={g.index for g in body.vertex_groups if g.name=='J_Bip_C_Head' or g.name.startswith(('Ruo_Hair','Ruo_Ear'))}
bpy.ops.object.mode_set(mode='EDIT');bpy.ops.mesh.select_all(action='DESELECT');bpy.ops.object.mode_set(mode='OBJECT')
for poly in body.data.polygons:
    poly.select=all(any(g.group in head_groups and g.weight>.01 for g in body.data.vertices[i].groups) for i in poly.vertices)
bpy.ops.object.mode_set(mode='EDIT');bpy.ops.mesh.separate(type='SELECTED');bpy.ops.object.mode_set(mode='OBJECT')
head_shell=next(o for o in bpy.context.selected_objects if o!=body)
head_shell.name='RuoMengTu_HeadShell'
rig['candidate']='2026-11-29 F; shaped eyes, swept temple layers, tailored folds and canvas seams'
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'RuoMengTu-Rigged.blend'),compress=True)
bpy.ops.object.select_all(action='DESELECT')
for ob in [face,body,head_shell,rig]:ob.select_set(True)
bpy.context.view_layer.objects.active=rig
path=OUT/'RuoMengTu-Rigged.glb';bpy.ops.export_scene.gltf(filepath=str(path),export_format='GLB',use_selection=True,export_skins=True,export_animations=False,export_yup=True)
raw=path.read_bytes();length=struct.unpack_from('<I',raw,12)[0];doc=json.loads(raw[20:20+length])
for mat in doc['materials']:
    if mat['name'].startswith('Ruo_Eyeline_'):mat['pbrMetallicRoughness']['baseColorFactor']=([1,1,1,1] if '_C' in mat['name'] else [.30,.22,.20,1])
    if mat['name']=='Ruo_BrownIris':mat['pbrMetallicRoughness']['baseColorFactor']=[1,1,1,1]
payload=json.dumps(doc,separators=(',',':')).encode();payload+=b' '*(-len(payload)%4);tail=raw[20+length:]
path.write_bytes(struct.pack('<4sII',b'glTF',2,20+len(payload)+len(tail))+struct.pack('<I4s',len(payload),b'JSON')+payload+tail)
(OUT/'polish-report.json').write_text(json.dumps({'candidate':'F','bones':len(rig.data.bones),'faceShapes':len(face.data.shape_keys.key_blocks),'editablePieces':len(pieces),'renderVertices':len(body.data.vertices)+len(face.data.vertices),'bodyAtlas':4096,'hairAtlas':2048,'supersampling':3},indent=2))
print('CANDIDATE F COMPLETE',flush=True);sys.stdout.flush();os._exit(0)
