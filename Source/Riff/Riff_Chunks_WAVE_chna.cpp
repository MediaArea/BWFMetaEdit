// BWF MetaEdit Riff - RIFF stuff for BWF MetaEdit
//
// This code was created in 2010 for the Library of Congress and the
// other federal government agencies participating in the Federal Agencies
// Digital Guidelines Initiative and it is in the public domain.
//
//+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++
//+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++

//---------------------------------------------------------------------------
#include "Riff/Riff_Chunks.h"
//---------------------------------------------------------------------------

//***************************************************************************
// WAVE chna (ITU-R BS.2076 / BS.2088 channel allocation chunk)
// Read only, the chunk is kept as is when the file is saved
//***************************************************************************

//---------------------------------------------------------------------------
void Riff_WAVE_chna::Read_Internal ()
{
    //Integrity
    if (Global->chna)
        throw exception_valid("2 chna chunks");

    //Reading
    Read_Internal_ReadAllInBuffer();

    //Filling
    Global->chna=new Riff_Base::global::chunk_chna;
    Global->chna->Size=Chunk.Content.Size;
    if (Chunk.Content.Size<4)
        return; //Malformed, nothing to parse

    //Parsing
    Get_L2(Global->chna->numTracks);
    Get_L2(Global->chna->numUIDs);

    //audioID entries, 40 bytes each; the chunk may be bigger than needed (space reserved for more entries)
    int64u Count=(Chunk.Content.Size-4)/40;
    if (Count>Global->chna->numUIDs)
        Count=Global->chna->numUIDs;
    for (int64u Pos=0; Pos<Count; Pos++)
    {
        Riff_Base::global::chunk_chna::audioID ID;
        Get_L2(ID.trackIndex);
        Get_String(12, ID.UID);
        Get_String(14, ID.trackRef);
        Get_String(11, ID.packRef);
        Skip_XX(1); //pad
        Global->chna->IDs.push_back(ID);
    }
}
