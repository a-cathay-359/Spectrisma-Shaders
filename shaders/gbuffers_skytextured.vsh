#version 330 compatibility

// 【内测 v2】天穹贴图顶点：只传纹理坐标与顶点色（太阳/月亮的四边形会被片元丢弃）

out vec2 texcoord;
flat out vec4 vcolor;

void main() {
    gl_Position = ftransform();
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vcolor = gl_Color;
}
