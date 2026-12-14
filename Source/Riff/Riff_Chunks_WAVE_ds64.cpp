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
#include <cstring>
//---------------------------------------------------------------------------

//***************************************************************************
// Read
//***************************************************************************

//---------------------------------------------------------------------------
void Riff_WAVE_ds64::Read_Internal ()
{
    //Integrity
    if (Global->ds64)
        throw exception_valid("2 ds64 chunks");

    //Reading
    Read_Internal_ReadAllInBuffer();

    //Parsing
    int64u riffSize, dataSize, sampleCount;
    int32u tableLength;
    Get_L8(riffSize);
    Get_L8(dataSize);
    Get_L8(sampleCount);
    Get_L4(tableLength);

    //Test
    if (riffSize<4)
        throw exception_valid("riffSize");
    if (28+((int64u)tableLength)*12>Chunk.Content.Size)
        throw exception_valid("ds64 tableLength");

    //Filling
    Global->ds64=new Riff_Base::global::chunk_ds64;
    Global->ds64->riffSize=riffSize;
    Global->ds64->dataSize=dataSize;
    Global->ds64->sampleCount=sampleCount;
    for (int32u Pos=0; Pos<tableLength; Pos++)
    {
        int32u chunkId;
        int64u chunkSize;
        Get_C4(chunkId);
        Get_L8(chunkSize);
        Global->ds64->table.push_back(Riff_Base::global::chunk_ds64::table_entry(chunkId, chunkSize));
    }

    if ((Global->IsRF64 || Global->IsBW64) && riffSize+8>Global->In.Size_Get())
    {
        if (!Global->TruncatedChunks.str().empty() )
            Global->TruncatedChunks << " ";
        Global->TruncatedChunks<< "The "
                               << (Global->IsBW64?"BW64":"RF64")
                               << " chunk should be "
                               << riffSize
                               << " bytes, but is "
                               << Global->In.Size_Get()-8
                               << " bytes.";
    }
}

//***************************************************************************
// Modify
//***************************************************************************

//---------------------------------------------------------------------------
void Riff_WAVE_ds64::Modify_Internal ()
{
    if (Global->ds64)
    {
        //Some files are corrupted by bad software (including BWF MetaEdit prior to v1.3.1), recreating sampleCount (also when ds64 is new)
        if (Global->IsBW64)
            Global->ds64->sampleCount=0; //Dummy value in BW64, "set to zero when writing" (ITU-R BS.2088)
        else if ((Global->ds64->sampleCount==0 || Global->ds64->sampleCount==(int64u)-1) && Global->ds64->dataSize!=(int64u)-1 && Global->fmt_ && Global->fmt_->blockAlignment) //Also when ds64 is created
            Global->ds64->sampleCount=Global->ds64->dataSize/Global->fmt_->blockAlignment;

        //Creating buffer
        int64u Size_Needed=28+((int64u)Global->ds64->table.size())*12;
        Chunk.Content.Buffer_Offset=0;
        if (Chunk.Content.Size<Size_Needed || Chunk.Content.Buffer==NULL)
        {
            //New buffer, existing content is kept (the chunk may be bigger than needed, e.g. a gap or a bigger table before) and new bytes are zeroes
            int64u Size_Old=Chunk.Content.Buffer?Chunk.Content.Size:0;
            if (Chunk.Content.Size<Size_Needed)
                Chunk.Content.Size=Size_Needed;
            int8u* Buffer_New=new int8u[(size_t)Chunk.Content.Size];
            memset(Buffer_New, '\0', (size_t)Chunk.Content.Size);
            if (Size_Old)
                memcpy(Buffer_New, Chunk.Content.Buffer, (size_t)Size_Old);
            delete[] Chunk.Content.Buffer; Chunk.Content.Buffer=Buffer_New;
        }
        else
        {
            //Same buffer, bytes after the table are kept (e.g. a gap) but entries of a previous bigger table are cleared
            int64u Table_Old_End=28+((int64u)LittleEndian2int32u(Chunk.Content.Buffer+24))*12;
            if (Table_Old_End>Chunk.Content.Size)
                Table_Old_End=Chunk.Content.Size;
            if (Table_Old_End>Size_Needed)
                memset(Chunk.Content.Buffer+(size_t)Size_Needed, '\0', (size_t)(Table_Old_End-Size_Needed));
        }

        Put_L8(Global->ds64->riffSize);
        Put_L8(Global->ds64->dataSize);
        Put_L8(Global->ds64->sampleCount);
        Put_L4((int32u)Global->ds64->table.size()); //tableLength
        for (size_t Pos=0; Pos<Global->ds64->table.size(); Pos++)
        {
            Put_C4(Global->ds64->table[Pos].chunkId);
            Put_L8(Global->ds64->table[Pos].chunkSize);
        }
    }

    Chunk.Content.IsModified=true;
    Chunk.Content.Size_IsModified=true;
}

//***************************************************************************
// Write
//***************************************************************************

//---------------------------------------------------------------------------
void Riff_WAVE_ds64::Write_Internal ()
{
    Riff_Base::Write_Internal(Chunk.Content.Buffer, (size_t)Chunk.Content.Size);
}

