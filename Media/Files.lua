-- Files: the lists of the fonts and bar textures that come with the addon (NairodCDM shared media).
-- Owner: Stylist (Media). Load: core, after Core\Position.lua.
-- Must not: write MyAuraBarsDB, read auras or call game API (a plain list of names and file names; only a load mark).
-- Fonts and bar textures that come with the addon. To add your own:
--   1. Copy the file into Media\Fonts (.ttf / .otf) or Media\Textures (.tga / .blp / .png).
--   2. Add a line to the matching list below: { "The name shown in menus", "file name" }.
--   3. Restart the game (a /reload doesn't see new files), then pick it in /mab.
--
-- Textures are tinted by the bar colour, so draw them in white / grey:
-- white = the full bar colour, darker = a darker shade. 256x32 works well.
--
-- Everything listed here is also offered to other addons through
-- LibSharedMedia when one of them loads it, and media other addons
-- register there show up in NairodCDM's menus too.
local _, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Position.lua") end    -- (T-505) per-file load mark

NS.MEDIA_FILES = {
    font = {
        { "Audiowide", "Audiowide-Regular.ttf" },
        { "Bai Jamjuree", "BaiJamjuree-SemiBold.ttf" },
        { "Barlow", "Barlow-Medium.ttf" },
        { "Barlow Condensed", "BarlowCondensed-SemiBold.ttf" },
        { "Bebas Neue", "BebasNeue-Regular.ttf" },
        { "Black Ops One", "BlackOpsOne-Regular.ttf" },
        { "Chakra Petch", "ChakraPetch-SemiBold.ttf" },
        { "Days One", "DaysOne-Regular.ttf" },
        { "Fira Sans", "FiraSans-Medium.ttf" },
        { "Fira Sans Condensed", "FiraSansCondensed-Medium.ttf" },
        { "Fjalla One", "FjallaOne-Regular.ttf" },
        { "Kanit", "Kanit-Medium.ttf" },
        { "Lato", "Lato-Bold.ttf" },
        { "Pathway Gothic One", "PathwayGothicOne-Regular.ttf" },
        { "Play", "Play-Bold.ttf" },
        { "Poppins", "Poppins-Medium.ttf" },
        { "PT Sans Narrow", "PT_Sans-Narrow-Web-Bold.ttf" },
        { "Rajdhani", "Rajdhani-SemiBold.ttf" },
        { "Righteous", "Righteous-Regular.ttf" },
        { "Ropa Sans", "RopaSans-Regular.ttf" },
        { "Russo One", "RussoOne-Regular.ttf" },
        { "Saira Condensed", "SairaCondensed-SemiBold.ttf" },
        { "Sarpanch", "Sarpanch-SemiBold.ttf" },
        { "Share Tech Mono", "ShareTechMono-Regular.ttf" },
        { "Titillium Web", "TitilliumWeb-SemiBold.ttf" },
        -- { "My font", "MyFont.ttf" },
    },
    statusbar = {
        { "MAB Smooth", "Smooth.tga" },
        { "MAB Gloss", "Gloss.tga" },
        { "MAB Glass", "Glass.tga" },
        { "MAB Cylinder", "Cylinder.tga" },
        { "MAB Bevel", "Bevel.tga" },
        { "MAB Minimal", "Minimal.tga" },
        { "MAB Matte", "Matte.tga" },
        { "MAB Split", "Split.tga" },
        { "MAB Fade", "Fade.tga" },
        { "MAB Backdrop", "Backdrop.tga" },
        { "MAB Satin", "Satin.tga" },
        { "MAB Halo", "Halo.tga" },
        { "MAB Sheen", "Sheen.tga" },
        { "MAB Chrome", "Chrome.tga" },
        { "MAB Inset", "Inset.tga" },
        { "MAB Edge", "Edge.tga" },
        { "MAB Underline", "Underline.tga" },
        { "MAB Pill", "Pill.tga" },
        { "MAB Pinstripe", "Pinstripe.tga" },
        { "MAB Grain", "Grain.tga" },
        { "MAB Ramp", "Ramp.tga" },
        -- { "My texture", "MyTexture.tga" },
    },
}
