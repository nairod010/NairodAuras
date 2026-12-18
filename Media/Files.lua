-- Files: the lists of the fonts and bar textures that come with the addon (NairodCDM shared media).
-- Owner: Stylist (Media). Load: core, after Core\Position.lua.
-- Must not: write NairodCDMDB, read auras or call game API (a plain list of names and file names; only a load mark).
-- Fonts and bar textures that come with the addon. To add your own:
--   1. Copy the file into Media\Fonts (.ttf / .otf) or Media\Textures (.tga / .blp / .png).
--   2. Add a line to the matching list below: { "The name shown in menus", "file name" }.
--   3. Restart the game (a /reload doesn't see new files), then pick it in /ncdm.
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
        { "Saira Semi Condensed", "SairaSemiCondensed-Bold.ttf" },
        { "Sarpanch", "Sarpanch-SemiBold.ttf" },
        { "Share Tech Mono", "ShareTechMono-Regular.ttf" },
        { "Titillium Web", "TitilliumWeb-SemiBold.ttf" },
        -- { "My font", "MyFont.ttf" },
    },
    statusbar = {
        { "NCDM Smooth", "Smooth.tga" },
        { "NCDM Gloss", "Gloss.tga" },
        { "NCDM Glass", "Glass.tga" },
        { "NCDM Cylinder", "Cylinder.tga" },
        { "NCDM Bevel", "Bevel.tga" },
        { "NCDM Minimal", "Minimal.tga" },
        { "NCDM Matte", "Matte.tga" },
        { "NCDM Split", "Split.tga" },
        { "NCDM Fade", "Fade.tga" },
        { "NCDM Backdrop", "Backdrop.tga" },
        { "NCDM Satin", "Satin.tga" },
        { "NCDM Halo", "Halo.tga" },
        { "NCDM Sheen", "Sheen.tga" },
        { "NCDM Chrome", "Chrome.tga" },
        { "NCDM Inset", "Inset.tga" },
        { "NCDM Edge", "Edge.tga" },
        { "NCDM Underline", "Underline.tga" },
        { "NCDM Pill", "Pill.tga" },
        { "NCDM Pinstripe", "Pinstripe.tga" },
        { "NCDM Grain", "Grain.tga" },
        { "NCDM Ramp", "Ramp.tga" },
        -- { "My texture", "MyTexture.tga" },
    },
}
