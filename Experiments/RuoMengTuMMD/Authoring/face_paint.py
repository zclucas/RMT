"""Paint facial volume without changing UV islands or expression topology."""
import bpy,bmesh,math

def paint_face(face,output,reshape=True, artwork=None):
    # Keep every expression in the same refined jaw coordinate system.
    for key in face.data.shape_keys.key_blocks:
        for point in key.data:
            z=point.co.z
            if reshape and z<1.573:
                amount=max(0,min(1,(1.573-z)/.055))
                point.co.x*=1-.13*amount
                point.co.z-=.004*amount*(1-min(1,abs(point.co.x)/.055))
    for v,p in zip(face.data.vertices,face.data.shape_keys.key_blocks[0].data):v.co=p.co
    def lin(c):return c/12.92 if c<.04045 else ((c+.055)/1.055)**2.4
    tint=face.data.color_attributes.new(name='RuoFaceRefined',type='FLOAT_COLOR',domain='POINT')
    for v in face.data.vertices:
        x,y,z=v.co
        front=max(0,min(1,(-y-.02)/.075))
        cheek=math.exp(-((abs(x)-.068)/.030)**2-((z-1.578)/.018)**2)*.36*front
        shadow=min(.14,(abs(x)/.135)**3*.11)*front
        color=[1-shadow,.865-shadow*.7,.813-shadow*.52]
        flush=[1,.65,.65]
        color=[a*(1-cheek)+b*cheek for a,b in zip(color,flush)]
        # A restrained warm upper-lid shadow and jaw transition give the face
        # volume in the unlit host without baking a hard directional light.
        lid=math.exp(-((abs(x)-.061)/.044)**4-((z-1.638)/.013)**2)*front*.13
        jaw=math.exp(-((z-1.516)/.012)**2)*front*.05
        color=[a*(1-lid-jaw)+b*(lid+jaw) for a,b in zip(color,[.80,.52,.46])]
        nose=math.exp(-(x/.010)**2-((z-1.579)/.007)**2)*front*.10
        color=[a*(1-nose)+b*nose for a,b in zip(color,[.96,.67,.65])]
        lip=math.exp(-(x/.016)**6-((z-1.547)/.0014)**2)*front*.28
        color=[a*(1-lip)+b*lip for a,b in zip(color,[.65,.35,.34])]
        if artwork is not None:
            tx=round(1417+x*480);ty=round(174-(z-1.50)*548)
            if 1353<=tx<1481 and 3<=ty<177:
                pixel=artwork[ty,tx]
                blend=.72*front*pixel[3]
                color=[a*(1-blend)+b*blend for a,b in zip(color,pixel[:3])]
        tint.data[v.index].color=tuple(lin(c) for c in color)+(1,)
    clone=face.copy();clone.data=face.data.copy();bpy.context.collection.objects.link(clone);clone.shape_key_clear();clone.modifiers.clear();clone.parent=None
    bm=bmesh.new();bm.from_mesh(clone.data)
    bmesh.ops.delete(bm,geom=[p for p in bm.faces if p.material_index!=3],context='FACES')
    bmesh.ops.delete(bm,geom=[v for v in bm.verts if not v.link_faces],context='VERTS')
    bm.to_mesh(clone.data);bm.free()
    material=bpy.data.materials.new('Temporary refined face bake');material.use_nodes=True
    nodes=material.node_tree.nodes;nodes.clear()
    vc=nodes.new('ShaderNodeVertexColor');vc.layer_name=tint.name
    emit=nodes.new('ShaderNodeEmission');out=nodes.new('ShaderNodeOutputMaterial')
    material.node_tree.links.new(vc.outputs['Color'],emit.inputs['Color']);material.node_tree.links.new(emit.outputs[0],out.inputs[0])
    image=bpy.data.images.new('Ruo_RefinedFacePaint',width=1024,height=1024,alpha=False)
    image.colorspace_settings.name='sRGB'
    target=nodes.new('ShaderNodeTexImage');target.image=image;nodes.active=target
    clone.data.materials.clear();clone.data.materials.append(material)
    for p in clone.data.polygons:p.material_index=0
    bpy.ops.object.select_all(action='DESELECT');clone.select_set(True);bpy.context.view_layer.objects.active=clone
    scene=bpy.context.scene;scene.render.engine='CYCLES';scene.cycles.samples=1;scene.render.bake.margin=8
    bpy.ops.object.bake(type='EMIT')
    image.filepath_raw=str(output/'refined-face-paint.png');image.file_format='PNG';image.save();image.pack()
    bpy.data.objects.remove(clone,do_unlink=True)
    final=face.data.materials[3].copy();final.name='Ruo_FaceSkinTintRefined'
    nodes=final.node_tree.nodes;nodes.clear()
    shader=nodes.new('ShaderNodeBsdfPrincipled');shader.inputs['Roughness'].default_value=.95
    tex=nodes.new('ShaderNodeTexImage');tex.image=image;out=nodes.new('ShaderNodeOutputMaterial')
    final.node_tree.links.new(tex.outputs['Color'],shader.inputs['Base Color']);final.node_tree.links.new(shader.outputs[0],out.inputs[0])
    face.data.materials[3]=final
    face.data.color_attributes.remove(tint)
