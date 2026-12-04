-- Generado por io.github.cjgarcia1229.monitor-layout
-- Vuelve a abrir Distribución de pantallas para cambiar la colocación de las pantallas.

local omarchy_gdk_scale = 2
hl.env("GDK_SCALE", tostring(omarchy_gdk_scale))

hl.monitor({ output = "eDP-1", mode = "2560x1600@59.97", position = "0x0", scale = 2 })
hl.monitor({ output = "HDMI-A-2", mode = "1920x1080@74.97", position = "1280x0", scale = 1.25 })
