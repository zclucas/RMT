"""Fit the project's layered character artwork to the neutral 3D meshes."""
import bpy
import math
import numpy as np
from mathutils import Vector

def artwork(root, out):
    package=(root/'Plugins/L2dHost/RuoMengTu.p2lrt').read_bytes()
    start=package.index(b'\x89PNG\r\n\x1a\n')
    end=package.index(b'IEND',start)+8
    path=out/'character-atlas.png'
    path.write_bytes(package[start:end])
    source=bpy.data.images.load(str(path))
    w,h=source.size
    data=np.empty(w*h*4,np.float32)
    source.pixels.foreach_get(data)
    # Blender numbers scanlines from the lower edge.
    return data.reshape(h,w,4)[::-1].copy()

def pigment(atlas, name, p, n, rgb):
    x,y,z=p
    detail_weight=1
    if 'QuadHoodie' in name:
        tx=138+x*535
        ty=68+(1.425-z)*560
        detail_weight=min(1,max(0,(abs(x)-.064)/.028))
        if x>0:detail_weight*=1-math.exp(-((x-.10)/.056)**4-((z-1.34)/.048)**4)
    elif 'Sleeve_' in name and 'Cuff' not in name:
        t=max(0,min(1,(1.411-z)/.398))
        tx=530+130*t+(abs(x)-(.18+.24*t))*540
        ty=15+260*t
    elif 'BodySkin' in name and .15<z<.835 and abs(x)<.17:
        sy=int(np.interp(z,[.15,.47,.835],[511,298,142]))
        row=atlas[sy,304:394]
        ids=np.flatnonzero(row[:,3]>.92)
        if len(ids)<4:return rgb
        local=min(1,max(0,.5+(abs(x)-.082)/.084))
        tex=row[round(ids[1]+local*(ids[-2]-ids[1]))]
        mix=(.86-.2*max(0,n.y))*min(1,(z-.15)/.055)
        return [c*(1-mix)+t*mix for c,t in zip(rgb,tex[:3])]
    elif 'SneakerTongue' in name:
        tx=1521+(abs(x)-.082)*650
        ty=108-z*770
    else:
        return rgb
    texel=atlas[min(440,max(0,round(ty))),min(1647,max(0,round(tx)))]
    if texel[3]<.9:return rgb
    mix=detail_weight*(.18 if 'Sleeve_' in name else .78)*min(1,max(0,(.55-n.y)*1.35))
    return [a*(1-mix)+b*mix for a,b in zip(rgb,texel[:3])]

def tile(atlas,box,name,out):
    x,y,r,b=box
    data=np.ascontiguousarray(atlas[y:b,x:r][::-1])
    im=bpy.data.images.new(name,width=r-x,height=b-y,alpha=True)
    im.pixels.foreach_set(data.ravel())
    im.filepath_raw=str(out/(name+'.png'))
    im.file_format='PNG'
    im.save()
    im.pack()
    return im

def painted_material(name,image):
    mat=bpy.data.materials.new(name)
    mat.use_nodes=True
    bsdf=mat.node_tree.nodes.get('Principled BSDF')
    tex=mat.node_tree.nodes.new('ShaderNodeTexImage')
    tex.image=image
    tex.extension='EXTEND'
    for source,target in [('Color','Base Color'),('Alpha','Alpha')]:
        mat.node_tree.links.new(tex.outputs[source],bsdf.inputs[target])
    return mat

def fringe(atlas,out,rig):
    # Sculpt the hair surface over the forehead and around both temples.
    # The alpha from the original locks defines the individual tapered tips.
    box=(1188,0,1350,211)
    image=tile(atlas,box,'RuoPaintedFringe',out)
    mat=painted_material('Ruo_IvoryHair_PaintedFringe',image)
    verts=[];faces=[];coords=[]
    rows,cols=72,72
    for j in range(rows+1):
        t=j/rows
        for i in range(cols+1):
            u=i/cols
            x=(u-.5)*.325
            z=1.832-t*.336-.044*t*(1-min(1,abs(x)/.15))
            dome=max(.025,1-((z-1.665)/.178)**2-(x/.177)**2)
            y=-.041-.121*math.sqrt(dome)
            verts.append((x,y,z));coords.append((u,1-t))
    for j in range(rows):
        for i in range(cols):
            tx=int(1188+(i+.5)/cols*162);ty=int((j+.5)/rows*211)
            if atlas[max(0,ty-2):ty+3,tx-2:tx+3,3].max()<.1:continue
            k=j*(cols+1)+i
            faces.append((k,k+cols+1,k+cols+2,k+1))
    me=bpy.data.meshes.new('Painted front locks');me.from_pydata(verts,[],faces);me.update()
    ob=bpy.data.objects.new('RuoMengTu_PaintedFringe',me)
    bpy.context.scene.collection.objects.link(ob);me.materials.append(mat)
    uv=me.uv_layers.new()
    for loop in me.loops:uv.data[loop.index].uv=coords[loop.vertex_index]
    for poly in me.polygons:poly.use_smooth=True
    head=ob.vertex_groups.new(name='J_Bip_C_Head');head.add(list(range(len(verts))),1,'REPLACE')
    ob.parent=rig
    mod=ob.modifiers.new('Head binding','ARMATURE');mod.object=rig
    return ob


def eyes(face,atlas,out):
    # Paint the white, iris and curved upper lid together on each existing
    # eye-white island. A single continuous surface avoids transparent
    # overlays writing depth over the iris in the desktop renderer.
    white_ids={i for poly in face.data.polygons if poly.material_index==4 for i in poly.vertices}
    for key in face.data.shape_keys.key_blocks:
        for i in white_ids:
            p=key.data[i].co
            center=.054 if p.x>0 else -.054
            p.x=center+(p.x-center)*1.38
            p.z=1.601+(p.z-1.601)*1.20
    for vertex,point in zip(face.data.vertices,face.data.shape_keys.key_blocks[0].data):vertex.co=point.co
    for side in [-1,1]:
        w,h=256,128
        yy,xx=np.mgrid[0:h,0:w]
        u=(xx+.5)/w;v=(yy+.5)/h
        upper=.13+.20*(2*u-1)**2-.085*side*(u-.5)
        lower=.91-.24*(2*u-1)**2
        base=np.empty((h,w,4),np.float32)
        base[:]=[1,.86,.81,1]
        inside=(v>=upper)&(v<lower)
        base[inside]=[.985,.945,.919,1]
        tx=(.5+(u-.50)/.54)*20
        ty=(v-.10)/.83*20
        iris=atlas[3+np.clip(ty.astype(int),0,19),2238+np.clip(tx.astype(int),0,19)]
        use=inside&(tx>=0)&(tx<20)&(ty>=0)&(ty<20)&(iris[:,:,3]>.4)
        base[use,:3]=np.minimum(1,iris[use,:3]*[1.09,1.055,1.035])
        base[inside&(((u-.433)/.035)**2+((v-.38)/.055)**2<1)]=[1,.96,.9,1]
        lid=(v>upper-.032)&(v<upper+.036+.031*(side*(u-.5)+.5))
        base[lid]=[.22,.115,.11,1]
        lowerline=(abs(v-lower)<.018)&(abs(u-.5)>.31)
        base[lowerline]=[.68,.44,.40,1]
        im=tile(base,(0,0,w,h),'PaintedEye'+str(side),out)
        mat=painted_material('Ruo_Iris_Illustrated'+str(side),im)
        index=len(face.data.materials);face.data.materials.append(mat)
        # Put all eye layers on the same painted field so primitive order
        # cannot erase parts of an iris or produce a second eyelid.
        for poly in face.data.polygons:
            if poly.material_index not in (1,2,4) or poly.center.x*side<=0:continue
            poly.material_index=index
            for li in poly.loop_indices:
                p=face.data.vertices[face.data.loops[li].vertex_index].co
                u=.5+(p.x-side*.052)/.075;v=.5+(p.z-1.601)/.049
                face.data.uv_layers.active.data[li].uv=(max(.002,min(.998,u)),max(.002,min(.998,v)))
def hood(atlas,out,rig):
    # The open V, raised shoulders and two lapels are one curved cloth panel.
    image=tile(atlas,(25,0,249,74),'IllustratedHood',out)
    mat=painted_material('Ruo_RefinedPaintAtlas_Hood',image)
    verts=[];coords=[];faces=[]
    rows,cols=32,72
    for j in range(rows+1):
        t=j/rows
        for i in range(cols+1):
            u=i/cols
            x=(u-.5)*.355
            flank=abs(2*u-1)
            y=-.114+.089*flank**1.8-.011*math.sin(math.pi*t)
            verts.append((x,y,1.521-.114*t-.014*flank**3))
            coords.append((u,1-t))
    for j in range(rows):
        for i in range(cols):
            tx=25+int((i+.5)*224/cols);ty=int((j+.5)*74/rows)
            if atlas[max(0,ty-2):ty+3,tx-2:tx+3,3].max()<.08:continue
            k=j*(cols+1)+i;faces.append((k,k+cols+1,k+cols+2,k+1))
    mesh=bpy.data.meshes.new('Collar folds');mesh.from_pydata(verts,[],faces);mesh.update()
    ob=bpy.data.objects.new('RuoMengTu_IllustratedHood',mesh);bpy.context.scene.collection.objects.link(ob)
    mesh.materials.append(mat);uv=mesh.uv_layers.new()
    for loop in mesh.loops:uv.data[loop.index].uv=coords[loop.vertex_index]
    for poly in mesh.polygons:poly.use_smooth=True
    group=ob.vertex_groups.new(name='J_Bip_C_UpperChest');group.add(list(range(len(verts))),1,'REPLACE')
    ob.parent=rig
    mod=ob.modifiers.new('Chest binding','ARMATURE');mod.object=rig
    return ob
def sleeve_art(ob,atlas,out,material):
    # Use a continuous projection along the sleeve. Fit both edges to the
    # silhouette of each painted row, sampling at full texture resolution.
    mesh=ob.data
    coords=np.array([tuple(ob.matrix_world@v.co) for v in mesh.vertices])
    height=coords[:,2]
    xs=np.abs(coords[:,0])
    levels=np.linspace(height.min(),height.max(),48)
    ranges=[xs[np.abs(height-level)<.018] for level in levels]
    left=np.interp(height,levels,[r.min() for r in ranges])
    right=np.interp(height,levels,[r.max() for r in ranges])
    frac=np.clip((xs-left)/np.maximum(.001,right-left),.03,.97)
    sy=np.interp(height,[height.min(),height.max()],[279,12])
    uv=mesh.uv_layers.active or mesh.uv_layers.new()
    targets=[]
    for y,f in zip(sy,frac):
        row=atlas[round(y),501:700,3]
        ids=np.flatnonzero(row>.92)
        x=ids[1]+f*(ids[-2]-ids[1])
        targets.append(((x+.5)/202,1-(y+.5)/282))
    for loop in mesh.loops:uv.data[loop.index].uv=targets[loop.vertex_index]
    mesh.materials.clear();mesh.materials.append(material)
    for poly in mesh.polygons:poly.material_index=0
    return ob
def finish_shoes(body, atlas, out):
    """Fit the two painted canvas uppers to the rounded front of each shoe."""
    mesh=body.data
    uv=mesh.uv_layers.active
    for side,box in [(-1,(1486,1,1558,115)),(1,(1578,1,1649,115))]:
        mat=painted_material('Ruo_WhiteSneakers_Canvas'+str(side),tile(atlas,box,'CanvasUpper'+str(side),out))
        slot=len(mesh.materials)
        mesh.materials.append(mat)
        # The ankle is skin. Restrict the upper to canvas in front of it.
        polys=[poly for poly in mesh.polygons if poly.center.x*side>0
               and poly.center.z<.139 and poly.center.y<.016 and poly.normal.y<.65]
        shoe_verts={i for poly in polys for i in poly.vertices}
        for i in shoe_verts:
            p=mesh.vertices[i].co
            toe=min(1,max(0,(-p.y-.047)/.075))
            p.x=side*.082+(p.x-side*.082)*(1-.12*toe)
            p.z-=.0045*toe*min(1,max(0,(p.z-.006)/.025))
        x0,y0,x1,y1=box
        for poly in polys:
            poly.material_index=slot
            for li in poly.loop_indices:
                p=mesh.vertices[mesh.loops[li].vertex_index].co
                # The distant sidewall keeps its rubber material. The near
                # wall joins the illustrated foxing at the toe.
                v=max(.032,min(.965,(p.z-.004)/.128))
                row=atlas[y0+round((1-v)*(y1-y0-1)),x0:x1,3]
                opaque=np.flatnonzero(row>.92)
                if len(opaque)<4:continue
                u=min(.98,max(.02,.5+(p.x-side*.082)/.089))
                tex_x=opaque[1]+u*(opaque[-2]-opaque[1])
                uv.data[li].uv=((tex_x+.5)/(x1-x0),v)
    mesh.update()
