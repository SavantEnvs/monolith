#pragma once
#include "CoreMinimal.h"
#include "Good.generated.h"

UCLASS()
class MOD_API AGood : public AActor
{
    GENERATED_BODY()
public:
    UPROPERTY(EditAnywhere)
    int32 Value;
};
