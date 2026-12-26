@{
    Tools = @{
        ffprobe = 'D:\06_Software\Utilities\02_Media\ffmpeg-2026-05-11-git-17bc88e67f-essentials_build\bin\ffprobe.exe'
        mkvmerge = 'D:\06_Software\Utilities\02_Media\MKVToolNix 21.0.0.x64\mkvmerge.exe'
        mkvpropedit = 'D:\06_Software\Utilities\02_Media\MKVToolNix 21.0.0.x64\mkvpropedit.exe'
        makemkvcon = 'C:\Program Files (x86)\MakeMKV\makemkvcon.exe'
        udfIso = 'F:\02_MediaTools\BluRayTools\Applications\UdfIsoCli\New-UdfIso.ps1'
    }
    VideoExtensions = @('.mkv', '.mp4', '.m4v', '.m2ts', '.mts', '.ts', '.avi', '.mov', '.wmv', '.flv', '.webm', '.mpg', '.mpeg', '.vob', '.m2v', '.asf', '.rmvb', '.ogv', '.3gp')
    MovieRoot = '0.MoviesData'
    SeriesRoot = '1.EpisodeData'
    MovieSpecials = '《Specials》'
    SeriesSpecials = '0.《Specials》'
    IgnoredSpecialFolders = @('CDs', 'Scans', 'BK', 'Booklets', 'Fonts', 'Subtitles')
    SpecialFolders = @{
        'OVAs' = 'OVA'
        'OADs' = 'OAD'
        'NCOP&ED' = 'NC'
        'SPs' = 'SP'
        'PVs' = 'PV'
        'MENUs' = 'MENU'
        'INFOs' = 'INFO'
        'NEXT' = 'NEXT'
    }
    SpecialOrder = @('OVA', 'OAD', 'StorySP', 'NC', 'SP', 'PV', 'MENU', 'INFO', 'NEXT')
    SpecialSubtypes = @{ IV = '真人节目、采访、舞台活动或制作花絮' }
    BareSpecialTypes = @('OVA', 'OAD')
    LanguageNames = @{
        jpn='Japanese'; eng='English'; chi='Chinese'; kor='Korean'
        fre='French'; ger='German'; ita='Italian'; spa='Spanish'
        por='Portuguese'; rus='Russian'; tha='Thai'; vie='Vietnamese'
        ara='Arabic'; hin='Hindi'; zho='Chinese'; und='Undetermined'
    }
    LanguageAliases = @{
        ja='jpn'; en='eng'; zh='chi'; ko='kor'; zh_cn='chi'; zho='chi'
        fra='fre'; fr='fre'; deu='ger'; de='ger'; it='ita'; es='spa'
        pt='por'; ru='rus'; th='tha'; vi='vie'; ar='ara'; hi='hin'
    }
    VideoLabels = @{
        h264='AVC'; hevc='HEVC'; av1='AV1'; mpeg2video='MPEG-2'; mpeg1video='MPEG-1'
        vc1='VC-1'; mpeg4='MPEG-4'; vp8='VP8'; vp9='VP9'; vvc='VVC'; prores='ProRes'
    }
    AudioLabels = @{
        aac='AAC'; ac3='AC-3'; eac3='E-AC-3'; flac='FLAC'; alac='ALAC'; mp2='MP2'
        mp3='MP3'; opus='OPUS'; vorbis='VORBIS'; mlp='MLP'; wavpack='WavPack'
    }
    SubtitleLabels = @{
        ass='ASS'; ssa='ASS'; subrip='SRT'; hdmv_pgs_subtitle='PGS'
        dvd_subtitle='VobSub'; webvtt='VTT'; mov_text='TX3G'; dvb_subtitle='DVB'
    }
    SubtitleOrder = @('简日双语', '简英双语', '简体双语', '简体中文', '官方原语', '其他')
}
